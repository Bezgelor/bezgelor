defmodule BezgelorWorld.Zone.HousingHooks do
  @moduledoc """
  A residence's zone instance (NexusForever `ResidenceMapInstance`), called
  from one-line hooks in `BezgelorWorld.Zone.Instance`.

  An instance of a residence world (World.tbl type 5) whose instance owner is
  `{:residence, id}` (`BezgelorWorld.Instances`, one instance per residence,
  visitors join it) loads that residence when it starts and is its only writer
  while it runs: decor, remodel, flags, name, privacy and plugs change here,
  are written to the database at once (`BezgelorDb.Housing`) and are
  broadcast to everyone in the residence, encoded once. A residence zone has
  no creatures, so the writes never hold up a creature tick.

  What the client is sent:

  - on map entry (`snapshot/1`, through `BezgelorWorld.Housing.Login`): the
    plug entities (EntityType Plug), ServerHousingResidences,
    ServerHousingPlots, ServerHousingResidenceDecor (100 per message,
    MessagesRemaining down to 0) and the housing action bar, which comes
    back when another bar in its slot ends (`BezgelorWorld.Zone.HouseBar`);
  - on world entry (`entered/3`): ServerHousingOwnership and what the
    mannequins wear (ServerCostume);
  - on every change: the residence, its plots or the changed decor.

  A mannequin's costume (ClientCostumeSave, type 1) is saved here too: checked
  and priced as a character's (`BezgelorWorld.Appearance.Costumes`), stored with
  the decor and shown to everyone (`Housing.Mannequins`).

  Logs are tagged `[Housing]`; telemetry `[:bezgelor, :housing, :decor |
  :remodel | :plug | :privacy | :rename]`.
  """

  alias BezgelorCore.EntityId
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.{
    ServerCostumeSaveResult,
    ServerEntityCreate,
    ServerEntityDestroy,
    ServerStoryPanelCustomShow
  }
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.Appearance.Costumes
  alias BezgelorWorld.Housing.{Mannequins, PlugPayment, Plugs, Residence, Rules}
  alias BezgelorWorld.Spell.Unit, as: Spell
  alias BezgelorWorld.Warplots
  alias BezgelorWorld.Zone.{HouseBar, HousingBuffs, HousingDoors, HousingMicrophone, HousingPlugs, HousingProps}

  require Logger

  # ClientHousingDecorUpdate operations (DecorUpdateOperation).
  @op_create 0
  @op_change 1
  @op_delete 2

  # ClientHousingPlugUpdate operations (HousingPlugOperation).
  @plug_place 1
  @plug_remove 2
  @plug_repair 4

  # Unit ids of plug entities: object ids above any other object counter.
  @plug_guid_base 0x0F00_0000
  # Currency type of credits.
  @credits 1
  # The residence columns that keep bought remodel options (`Rules.remodel/2`), not remodel choices.
  @unlock_keys [:unlocked_wallpapers, :unlocked_decor]

  @doc "The residence id this zone instance is for, or nil."
  @spec residence_id(map()) :: non_neg_integer() | nil
  def residence_id(state) do
    case get_in(state, [:zone_data, :instance, :owner]) do
      {:residence, id} -> id
      _ -> nil
    end
  end

  @doc "Load the residence when this zone is a residence's instance."
  @spec zone_loaded(map()) :: map()
  def zone_loaded(state) do
    case residence_id(state) do
      nil ->
        state

      id ->
        case safe_db(fn -> Db.load(id) end) do
          nil ->
            Logger.warning(
              "[Housing] residence #{id} not found for #{state.zone_id}/#{state.instance_id}"
            )

            state

          row ->
            residence = row |> Residence.from_db() |> settle_house_plug()
            {residence, builds} = finish_builds(residence)

            Logger.info(
              "[Housing] residence #{id} (#{residence.owner_name}) loaded in #{state.zone_id}/#{state.instance_id}: " <>
                "#{length(Residence.placed(residence))} placed, #{length(Residence.crated(residence))} crated"
            )

            state
            |> Map.put(:housing, %{
              residence: residence,
              edit_mode: MapSet.new(),
              builds: builds,
              nodes: %{},
              decays: %{},
              props: %{}
            })
            |> HousingPlugs.loaded()
            |> HousingProps.reconcile()
            |> spawn_units(residence)
        end
    end
  end

  # The units of the ground itself: a warplot's arrival room, or a house's island.
  defp spawn_units(state, residence) do
    if Warplots.warplot?(residence) do
      BezgelorWorld.Zone.WarplotServices.spawn(state)
    else
      state
      |> BezgelorWorld.Zone.HousingExit.spawn()
      |> BezgelorWorld.Zone.HousingVendor.spawn()
      |> HousingMicrophone.sync()
      |> elem(0)
    end
  end

  # A house that doesn't fit the house plot (the "Granok House", 125, which the
  # vendor once offered) holds the client on the loading screen for good: it
  # becomes the house it stands for (`Rules.settled_house_plug/2`).
  defp settle_house_plug(residence) do
    Enum.reduce(residence.plots, residence, fn {index, plot}, r ->
      case Rules.settled_house_plug(plot, plot.plug_item_id) do
        same when same == plot.plug_item_id ->
          r

        plug ->
          Logger.warning(
            "[Housing] residence #{r.id} plot #{index}: plug #{plot.plug_item_id} doesn't fit the house plot, now #{plug}"
          )

          safe_db(fn -> Db.put_plot(r.id, index, %{plug_item_id: plug}) end)
          Residence.put_plot(r, index, %{plug_item_id: plug})
      end
    end)
  end

  # A plug still building when the residence was saved is done by now, and a
  # finished plug stored as NexusForever's Complete (1, which the client reads as
  # a build under way) becomes the client's finished state (4).
  defp finish_builds(residence) do
    done =
      for {index, %{build_state: s, plug_item_id: plug}} <- residence.plots,
          plug > 0 and s != Rules.build_complete(),
          do: index

    residence =
      Enum.reduce(done, residence, fn index, r ->
        safe_db(fn -> Db.put_plot(r.id, index, %{build_state: Rules.build_complete()}) end)
        Residence.put_plot(r, index, %{build_state: Rules.build_complete()})
      end)

    {residence, %{}}
  end

  @doc "The residence the zone holds, or nil."
  def residence(state), do: get_in(state, [:housing, :residence])

  # -- entry ----------------------------------------------------------------------------

  @doc """
  The packets of a player's map entry into this residence (structs): plug
  entities, residences, plots, decor messages. Empty for a zone without a
  residence.

  The plugs come first, as in NexusForever (`OnAddToMap`). A house, its floor
  and its interior are the plug's own world, which the client loads when it
  gets the plug's entity. Its loading screen waits for the plots and for the
  world around the player (`0x1403e8000`), and the player starts to move when
  the screen goes: a plug sent later loads while a player who arrives inside
  the house is already falling.
  """
  @spec snapshot(map()) :: [struct()]
  def snapshot(state) do
    case residence(state) do
      # (A warplot battle's map has the warplots of both sides.)
      nil ->
        BezgelorWorld.Warplots.Field.packets(get_in(state, [:pvp, :warplots]))

      r ->
        plug_entities(r) ++
          [
            %P.ServerHousingResidences{residences: [Residence.packet_residence(r)]},
            %P.ServerHousingPlots{
              residence_id: r.id,
              plots: Residence.packet_plots(r, DateTime.utc_now(), settled: true)
            }
          ] ++ HousingProps.as_seen(r, P.decor_messages(Residence.packet_decor_list(r)))
    end
  end

  @doc "A player entered the residence: what it may do here."
  @spec entered(map(), non_neg_integer(), pid()) :: map()
  def entered(state, guid, connection) do
    case {residence(state), get_in(state, [:player_info, guid, :character])} do
      {nil, _} ->
        state

      {r, %{id: cid, name: name} = character} ->
        relation = Residence.relation(r, character)

        send_to(connection, [
          %P.ServerHousingOwnership{residence_id: r.id, ownership: Rules.ownership(relation)}
          | Mannequins.costume_packets(r.decor)
        ])

        Logger.info("[Housing] #{name} entered residence #{r.id} (#{Rules.relation_name(relation)})")

        Bezgelor.Events.emit(:housing_entered, %{
          character_id: cid,
          residence_id: r.id,
          relation: Rules.relation_name(relation),
          visitors: visitor_count(state, r),
          owner_character_id: r.owner_id,
          participant_character_ids: List.wrap(r.owner_id)
        })

        # The map entry sent the house's action bar (`BezgelorWorld.Housing.Login`), to a visitor too.
        state = put_in(state.player_info[guid], HouseBar.entered(state.player_info[guid]))
        HousingProps.introduce(state, connection)
        HousingMicrophone.entered(state, guid, connection)
        HousingBuffs.entered(state)

      _ ->
        state
    end
  end

  # The players in the residence who are not its owner, on whichever of the owner's characters.
  defp visitor_count(state, r) do
    Enum.count(state.player_info, fn
      {_guid, %{character: %{id: cid} = character}} ->
        cid != r.owner_id and (r.owner_account_id == nil or Map.get(character, :account_id) != r.owner_account_id)

      _ ->
        false
    end)
  end

  @doc "A player left: forget its edit mode."
  @spec left(map(), non_neg_integer()) :: map()
  def left(state, guid) do
    case state[:housing] do
      nil -> state
      h -> HousingBuffs.left(%{state | housing: %{h | edit_mode: MapSet.delete(h.edit_mode, guid)}}, guid)
    end
  end

  @doc "The entities of a residence's plugs. `offset` sets the unit ids of a second residence on the same map apart."
  @spec plug_entities(map(), non_neg_integer()) :: [struct()]
  def plug_entities(r, offset \\ 0) do
    for {index, plot} <- Enum.sort(r.plots),
        plot.plug_item_id > 0,
        packet = plug_entity(r, index, plot),
        do: %{packet | guid: plug_guid(offset + index)}
  end

  defp plug_entity(r, index, plot) do
    with %{} = info <- Data.plot_info(plot.plot_info_id),
         %{} = plug <- Data.plug(plot.plug_item_id) do
      # The plug's world for its facing (worldIdPlug00..03; NexusForever always
      # uses 00).
      world =
        case Map.get(plug, String.to_atom("worldIdPlug0#{plug_facing(r, index, plot)}"), 0) do
          0 -> plug.worldIdPlug00
          w -> w
        end

      %ServerEntityCreate{
        guid: plug_guid(index),
        entity_type: ServerEntityCreate.plug_type(),
        socket_id: info.worldSocketId,
        plug_id: world,
        plug_flags: 63,
        faction1: 0,
        faction2: 0
      }
    else
      _ -> nil
    end
  end

  # A warplot's plugs all stand the way its property faces (`Warplots.Rules.facing/0`).
  defp plug_facing(%{guild_owner_id: id} = r, _index, plot) when is_integer(id), do: property_facing(r, plot)

  # The house always stands the way its property faces: the client places the
  # house's parts and doors by HousingPropertyInfo's facing (0x1405af080) and
  # doesn't let a player turn a house. Other facings of a house plug are often a
  # placeholder world (1699) without a house.
  defp plug_facing(r, 0, plot), do: property_facing(r, plot)
  defp plug_facing(_r, _index, plot), do: Rules.facing(plot.plug_facing)

  defp property_facing(r, plot) do
    case Data.property(r.property_info_id) do
      %{housingFacingEnum: facing} -> Rules.facing(facing)
      _ -> Rules.facing(plot.plug_facing)
    end
  end

  defp plug_guid(index), do: EntityId.build(:object, @plug_guid_base + index)

  # -- requests from the residence's players -------------------------------------------

  @doc """
  A request from player `guid` (ClientHousing* messages, through
  `BezgelorWorld.Handler.HousingHandler`): `{:decor_update, op, entries}`,
  `{:crate_all, residence}`, `{:remodel, request}`, `{:flags, request}`,
  `{:rename, name}`, `{:privacy, level}`, `{:plug, request}`, `{:edit_mode,
  enabled}`, `{:dress_mannequin, request}` (a ClientCostumeSave).
  """
  @spec cast(map(), non_neg_integer() | {:arriving, map()}, tuple()) :: map()
  # A client that is still loading into the residence: it reports the house's doors as soon as it has
  # the house, which is before it enters the world, and it reports them once.
  def cast(state, {:arriving, character}, {:place_decor, request}) do
    case residence(state) do
      nil -> state
      r -> HousingDoors.report(state, r, %{character: character}, request)
    end
  end

  def cast(state, guid, request) do
    with %{} = r <- residence(state),
         %{character: %{id: cid} = character, connection: connection} <-
           get_in(state, [:player_info, guid]) do
      ctx = %{
        guid: guid,
        character: character,
        connection: connection,
        relation: Residence.relation(r, character)
      }

      BezgelorWorld.LogPlayer.during([character_id: cid, character: character.name], fn ->
        state |> handle(r, ctx, request) |> reconcile_props(r.decor)
      end)
    else
      _ ->
        Logger.warning("[Housing] #{inspect(elem(request, 0))} from #{guid} outside a residence")
        state
    end
  end

  # The usable decor's props follow the decor, when the decor changed (a term compare that is
  # instant while the map is the same one).
  defp reconcile_props(state, decor_before) do
    case residence(state) do
      %{decor: ^decor_before} -> state
      _ -> HousingProps.reconcile(state, decor_before)
    end
  end

  defp handle(state, r, ctx, {:decor_update, op, entries}) do
    cond do
      not Rules.may_decorate?(ctx.relation) ->
        refuse(ctx, r, 14, "decor #{op} without permission")
        resync(ctx, r, entries)
        state

      Enum.any?(entries, &(target(&1.residence) != r.id)) ->
        refuse(ctx, r, 38, "decor for another residence")
        state

      true ->
        before = r.decor

        {r, changed, deleted, errors} =
          Enum.reduce(entries, {r, [], [], []}, &decor_entry(op, ctx, &1, &2))

        {r, freed} = unlink_orphans(r)

        for {code, entry} <- Enum.reverse(errors) do
          refuse(ctx, r, code, "decor #{op} #{entry.id}/#{entry.decor_info_id}")
        end

        # (Before the decor: the client looks a mannequin's costume up by the index its entry names.)
        broadcast(state, Mannequins.costume_packets(r.decor, before))

        resync(ctx, r, for({_code, e} <- errors, e.id > 0, do: e))

        packets =
          Enum.reverse(changed) ++
            freed ++
            Enum.map(Enum.reverse(deleted), &Residence.packet_decor_deleted(r, &1))

        if packets != [], do: broadcast(state, P.decor_messages(packets))

        if changed != [] or deleted != [] do
          Logger.info(
            "[Housing] #{ctx.character.name} decor #{op_name(op)} in residence #{r.id}: " <>
              "#{length(changed)} changed, #{length(deleted)} destroyed, #{length(errors)} refused"
          )
        end

        put_residence(state, r)
    end
  end

  defp handle(state, r, ctx, {:crate_all, residence}) do
    cond do
      target(residence) != r.id ->
        refuse(ctx, r, 38, "crate all of another residence") && state

      not Rules.may_decorate?(ctx.relation) ->
        refuse(ctx, r, 14, "crate all without permission") && state

      true ->
        if r |> Residence.placed() |> Enum.any?(&Mannequins.dressed?/1),
          do: refuse(ctx, r, {:dressed, 29}, "crate all: a dressed mannequin stays")

        crate(state, r, ctx.character.name, &(&1.decor_type != 0 and not Mannequins.dressed?(&1)), :crate_all)
    end
  end

  defp handle(state, r, ctx, {:dress_mannequin, request}) do
    decor = Map.get(r.decor, request.mannequin_decor_id)
    account = %{account_id: Map.get(ctx.character, :account_id), character: ctx.character}
    request = Mannequins.request(request)

    with :ok <- may_dress(ctx, decor, request.index),
         {:ok, items, cost} <- Costumes.check(account, request, Mannequins.costume(decor.mannequin)),
         dressed = Mannequins.dress(decor, request.visibility_mask, items),
         :ok <- pay_costume(ctx, account, cost, request.use_service_token, r.id, dressed) do
      Logger.info("[Housing] #{ctx.character.name} dressed mannequin #{decor.id} in residence #{r.id} (#{cost} credits of dye)")
      :telemetry.execute([:bezgelor, :housing, :mannequin], %{count: 1}, %{action: :dressed})
      r2 = Residence.put_decor(r, dressed)
      broadcast(state, Mannequins.costume_packets(r2.decor, r.decor))
      send_to(ctx.connection, [%ServerCostumeSaveResult{index: request.index, type: request.type, result: :saved}])
      put_residence(state, r2)
    else
      {:error, result} ->
        Logger.warning("[Housing] #{ctx.character.name} refused in residence #{r.id}: mannequin #{request.mannequin_decor_id}: #{result}")
        :telemetry.execute([:bezgelor, :housing, :mannequin], %{count: 1}, %{action: :refused, reason: result})
        send_to(ctx.connection, [%ServerCostumeSaveResult{index: max(request.index, 0), type: request.type, result: result}])
        state
    end
  end

  defp handle(state, r, ctx, {:remodel, request}) do
    with true <- target(request.residence) == r.id || {:error, 38},
         true <- Rules.may_manage?(ctx.relation) || {:error, 14},
         {:ok, attrs, prices} <- Rules.remodel(r, request, facts(ctx)) |> remodel_error(),
         :ok <- pay(ctx, prices, fn -> with({:ok, _} <- Db.update(r.id, attrs), do: :ok) end) do
      r = Residence.update(r, attrs)
      broadcast(state, [%P.ServerHousingResidences{residences: [Residence.packet_residence(r)]}])

      changed = Map.drop(attrs, @unlock_keys)

      Logger.info(
        "[Housing] #{ctx.character.name} remodelled residence #{r.id}: #{inspect(changed)}" <>
          if(prices == [], do: " (owned)", else: " for #{inspect(prices)}")
      )

      emit(ctx, :housing_remodelled, r, %{fields: Map.keys(changed)})

      put_residence(state, r)
    else
      {:error, code} ->
        refuse(ctx, r, code, "remodel #{inspect(Map.delete(request, :residence))}")
        state
    end
  end

  defp handle(state, r, ctx, {:interior_wallpaper, %{decor: entries}}) do
    # The room (WorldZone id) comes in the entry's flags.
    # Keep the last choice (including removal) before pricing or unlocking any option.
    slots =
      entries
      |> Enum.reverse()
      |> Enum.reject(&(&1.decor_info_id == 0))
      |> Enum.uniq_by(&{&1.flags, &1.hook_index})
      |> Enum.reverse()
      |> Enum.map(&{&1.flags, &1.hook_index, &1.decor_info_id})

    cond do
      not Rules.may_decorate?(ctx.relation) ->
        refuse(ctx, r, 14, "interior wallpaper without permission")
        state

      slots == [] ->
        state

      true ->
        case wallpaper_changes(r, slots, facts(ctx)) do
          {:ok, r2, removed, added, prices, owned} ->
            r2 = Residence.update(r2, %{unlocked_wallpapers: owned})

            write = fn ->
              Db.delete_decor(r.id, removed)

              with {:ok, _} <- Db.update(r.id, %{unlocked_wallpapers: owned}),
                   do: Db.insert_decor(r.id, Enum.map(added, &Residence.decor_to_db/1))
            end

            case pay(ctx, prices, write) do
              {:ok, rows} ->
                new = Enum.map(rows, &Residence.decor_from_db/1)
                r2 = Enum.reduce(new, r2, &Residence.put_decor(&2, &1))

                packets =
                  Enum.map(removed, &Residence.packet_decor_deleted(r2, &1)) ++
                    Enum.map(new, &Residence.packet_decor(r2, &1))

                broadcast(state, P.decor_messages(packets))

                # A new unlock: the client's wallpaper lists show a row free from the unlock bits of
                # ServerHousingResidences, so it gets them now, not on its next entry.
                if owned != Rules.unlocked(r, :unlocked_wallpapers),
                  do:
                    broadcast(state, [
                      %P.ServerHousingResidences{residences: [Residence.packet_residence(r2)]}
                    ])

                Logger.info(
                  "[Housing] #{ctx.character.name} changed interior wallpaper of residence #{r.id}: #{inspect(slots)}"
                )

                emit(ctx, :housing_remodelled, r, %{fields: [:interior_wallpaper]})

                put_residence(state, r2)

              {:error, code} ->
                refuse(ctx, r, code, "interior wallpaper #{inspect(slots)}")
                state
            end

          {:error, code} ->
            refuse(ctx, r, code, "interior wallpaper #{inspect(slots)}")
            state
        end
    end
  end

  defp handle(state, r, ctx, {:flags, request}) do
    with true <- target(request.residence) == r.id || {:error, 38},
         true <- Rules.may_manage?(ctx.relation) || {:error, 14},
         true <-
           (Rules.split_ok?(request.harvest_split) and Rules.split_ok?(request.garden_split)) ||
             {:error, 1} do
      attrs = %{
        flags: request.flags,
        resource_sharing: request.harvest_split,
        garden_sharing: request.garden_split
      }

      update_residence(state, r, ctx, attrs, "flags")
    else
      {:error, code} ->
        refuse(ctx, r, code, "flags update")
        state
    end
  end

  defp handle(state, r, ctx, {:rename, name}) do
    case Rules.may_manage?(ctx.relation) && BezgelorWorld.Housing.Names.validate(name) do
      false ->
        refuse(ctx, r, 14, "rename without permission")
        state

      {:ok, name} ->
        state = update_residence(state, r, ctx, %{name: name}, "name")
        emit(ctx, :housing_renamed, r, %{})
        state

      {:error, code} ->
        refuse(ctx, r, code, "rename to #{inspect(name)}")
        state
    end
  end

  defp handle(state, r, ctx, {:privacy, level}) do
    cond do
      not Rules.may_manage?(ctx.relation) ->
        refuse(ctx, r, 14, "privacy without permission")
        state

      not Rules.privacy_level?(level) ->
        refuse(ctx, r, 1, "privacy level #{level}")
        state

      true ->
        set_privacy(state, r, level, ctx.character.name)
    end
  end

  defp handle(state, r, ctx, {:plug, request}) do
    with true <- target(request.residence) == r.id || {:error, 38},
         %{} = plot <- Residence.plot_by_info(r, request.plot_info_id) || {:error, 35},
         :ok <- may_plug(ctx, plot, request) do
      plug_request(state, r, ctx, plot, request)
    else
      {:error, code} ->
        refuse(ctx, r, code, "plug #{request.operation} on plot info #{request.plot_info_id}")
        state
    end
  end

  # The client reports the decor it attached itself (the house's door): the zone spawns the active
  # prop; the door is used with ClientHousingDoorInteraction (`Zone.HousingDoors`).
  defp handle(state, r, ctx, {:place_decor, request}), do: HousingDoors.report(state, r, ctx, request)
  defp handle(state, _r, ctx, {:door, _request}), do: HousingDoors.interact(state, ctx, ctx.guid)

  defp handle(state, r, ctx, {:edit_mode, enabled}) do
    Logger.debug("[Housing] #{ctx.character.name} edit mode #{enabled} in residence #{r.id}")
    h = state.housing

    edit =
      if enabled,
        do: MapSet.put(h.edit_mode, ctx.guid),
        else: MapSet.delete(h.edit_mode, ctx.guid)

    %{state | housing: %{h | edit_mode: edit}}
  end

  # A GM sets a plug's remaining upkeep (`/c house decay`): the plot decays in `seconds`.
  defp handle(state, r, ctx, {:admin_upkeep, index, seconds}) do
    # (Only the GM chat command sends this: the client's messages can't.)
    with %{plug_item_id: plug} when plug > 0 <- r.plots[index],
         true <- Plugs.upkeep(Data.plug(plug)) != nil || {:error, 35} do
      at = DateTime.utc_now() |> DateTime.add(max(seconds, 0), :second) |> DateTime.truncate(:second)
      set_plot(state, r, index, %{upkeep_expires_at: at}, ctx.character.name)
    else
      {:error, code} ->
        refuse(ctx, r, code, "upkeep of plot #{index}")
        state

      _ ->
        refuse(ctx, r, 35, "upkeep of plot #{index}: no plug with upkeep")
        state
    end
  end

  defp handle(state, _r, _ctx, request) do
    Logger.warning("[Housing] unknown request #{inspect(request, limit: 5)}")
    state
  end

  # An interior wallpaper (a HousingWallpaperInfo row) the residence has bought before, or shows now,
  # is free (`Rules.remodel/2`): the new ones and the ones they replace are kept in its unlocks, which
  # the client's interior list reads as the exterior lists do (`Rules.unlock_bits/1`).
  defp wallpaper_changes(r, slots, facts) do
    shown = for %{decor_type: 3, decor_info_id: id} <- Map.values(r.decor), do: id
    owned = Rules.unlock(Rules.unlocked(r, :unlocked_wallpapers), shown)

    Enum.reduce_while(slots, {:ok, r, [], [], [], owned}, fn {zone, hook, id},
                                                             {:ok, r, removed, added, prices,
                                                              owned} ->
      case Residence.set_wallpaper(r, zone, hook, id) |> open_option(owned, id, facts) do
        {:ok, r, old, new, price} ->
          price = if Rules.owned?(owned, :wallpaper, id), do: nil, else: price
          owned = if new, do: Rules.unlock(owned, [id]), else: owned

          {:cont,
           {:ok, r, removed ++ old, added ++ List.wrap(new), prices ++ List.wrap(price), owned}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
  end

  # An option that is locked for the player is refused, as the exterior's are.
  defp open_option({:ok, _, _, _, _} = change, owned, id, facts),
    do: if(Rules.open?(owned, :wallpaper, id, facts), do: change, else: remodel_error({:error, :locked}))

  defp open_option(error, _owned, _id, _facts), do: error

  defp remodel_error({:error, :invalid_option}), do: {:error, 1}
  defp remodel_error({:error, :locked}), do: {:error, 1}
  defp remodel_error(other), do: other

  # The remodelling player's prerequisite facts, which lock an option: achievements and titles, and the live
  # events that are on (a holiday's skies and music ask for its PublicEvent). `type`: the conditions about an account
  # hold for a player only (two skies ask for its Cosmic Reward Points).
  defp facts(ctx) do
    on = BezgelorWorld.LiveEvents.public_event_ids()
    Spell.player_facts(ctx.character, %{type: :player, public_events: on})
  end

  defp op_name(@op_create), do: :create
  defp op_name(@op_change), do: :change
  defp op_name(@op_delete), do: :delete
  defp op_name(other), do: other

  defp may_dress(ctx, decor, index) do
    cond do
      not Rules.may_decorate?(ctx.relation) -> {:error, :unknown_mannequin_error}
      not match?(%{mannequin: %{index: i}} when is_integer(i), decor) -> {:error, :unknown_mannequin_error}
      decor.mannequin.index != index -> {:error, :invalid_mannequin_index}
      true -> :ok
    end
  end

  defp pay_costume(ctx, account, cost, use_tokens, residence_id, decor) do
    write = fn ->
      Db.save_mannequin(residence_id, decor.id, decor.decor_info_id, Mannequins.to_db(decor.mannequin))
    end

    if use_tokens and cost > 0 do
      case safe_db(fn -> Costumes.save_with_service_tokens(account, write) end) do
        {:ok, packets} -> send_to(ctx.connection, packets)
        {:error, :not_enough_tokens} = error -> error
        _ -> {:error, :unknown_error}
      end
    else
      prices = if cost > 0, do: [{@credits, cost}], else: []

      case pay(ctx, prices, write, :dye) do
        :ok -> :ok
        {:error, 21} -> {:error, :insufficient_funds}
        _ -> {:error, :unknown_error}
      end
    end
  end

  defp target({_realm, id}), do: id
  defp target(id), do: id

  # One decor entry of a ClientHousingDecorUpdate.
  defp decor_entry(@op_create, ctx, entry, {r, changed, deleted, errors}) do
    with {:ok, decor, price} <- Residence.create_decor(r, entry),
         {:ok, [row]} <- pay_insert(ctx, r.id, decor, price) do
      decor = %{decor | id: row.id}
      r = Residence.put_decor(r, decor)

      emit(ctx, :housing_decor_acquired, r, %{
        decor_info_id: decor.decor_info_id,
        count: 1,
        source: :vendor,
        paid: price != nil,
        relation: ctx.relation
      })

      if decor.decor_type != Rules.crate(),
        do:
          emit(ctx, :housing_decor_placed, r, %{
            decor_info_id: decor.decor_info_id,
            count: 1,
            bought: true
          })

      {r, [Residence.packet_decor(r, decor) | changed], deleted, errors}
    else
      {:error, code} when is_integer(code) -> {r, changed, deleted, [{code, entry} | errors]}
      _ -> {r, changed, deleted, [{28, entry} | errors]}
    end
  end

  defp decor_entry(@op_change, ctx, entry, {r, changed, deleted, errors}) do
    before = Map.get(r.decor, entry.id)

    with {:ok, r2, decor} <- Residence.change_decor(r, HousingProps.as_stored(r, entry)),
         :ok <-
           safe_db(fn -> Db.update_decor(r.id, [{decor.id, Residence.decor_to_db(decor)}]) end) ||
             {:error, 29} do
      change_event(ctx, r2, before, decor)
      {r2, [Residence.packet_decor(r2, decor) | changed], deleted, errors}
    else
      {:error, code} -> {r, changed, deleted, [{code, entry} | errors]}
    end
  end

  defp decor_entry(@op_delete, ctx, entry, {r, changed, deleted, errors}) do
    with true <- Rules.may_destroy?(ctx.relation) || {:error, 14},
         false <- Mannequins.dressed?(Map.get(r.decor, entry.id)) && {:error, {:dressed, 30}},
         {:ok, r2} <- Residence.delete_decor(r, entry.id) do
      safe_db(fn -> Db.delete_decor(r.id, [entry.id]) end)

      emit(ctx, :housing_decor_removed, r, %{
        how: :destroyed,
        count: 1,
        decor_info_id: r.decor[entry.id].decor_info_id
      })

      {r2, changed, [entry.id | deleted], errors}
    else
      {:error, code} ->
        {r, changed, deleted, [{code, entry} | errors]}
    end
  end

  defp decor_entry(op, _ctx, entry, {r, changed, deleted, errors}) do
    Logger.warning("[Housing] decor update operation #{op} isn't known")
    {r, changed, deleted, [{1, entry} | errors]}
  end

  # The stream event of a decor change: out of the crate, back in, or moved.
  defp change_event(ctx, r, %{decor_type: 0}, %{decor_type: t} = d) when t != 0,
    do:
      emit(ctx, :housing_decor_placed, r, %{
        decor_info_id: d.decor_info_id,
        count: 1,
        bought: false
      })

  defp change_event(ctx, r, %{decor_type: t}, %{decor_type: 0} = d) when t != 0,
    do:
      emit(ctx, :housing_decor_removed, r, %{
        how: :crated,
        count: 1,
        decor_info_id: d.decor_info_id
      })

  defp change_event(ctx, r, %{decor_type: t}, %{decor_type: t2}) when t != 0 and t2 != 0,
    do: emit(ctx, :housing_decor_moved, r, %{})

  defp change_event(_ctx, _r, _before, _after), do: :ok

  # A housing stream event by the request's player.
  defp emit(ctx, name, r, attrs),
    do:
      Bezgelor.Events.emit(
        name,
        Map.merge(%{character_id: ctx.character.id, residence_id: r.id}, attrs)
      )

  # Insert a bought decor and take its price in one transaction.
  defp pay_insert(ctx, residence_id, decor, price) do
    case pay(ctx, List.wrap(price), fn ->
           Db.insert_decor(residence_id, [Residence.decor_to_db(decor)])
         end) do
      {:ok, rows} -> {:ok, rows}
      :ok -> {:error, 28}
      {:error, _} = error -> error
    end
  end

  # Run `write` and take `prices` (`[{currency, amount}]`) from the player in
  # one transaction; the player gets its currency updates. `{:error, 21}`
  # (Decor_CannotAfford) when it can't pay.
  defp pay(ctx, prices, write, reason \\ :housing) do
    cid = ctx.character.id
    totals = Enum.reduce(prices, %{}, fn {c, a}, acc -> Map.update(acc, c, a, &(&1 + a)) end)

    money =
      if totals == %{}, do: %{}, else: safe_db(fn -> BezgelorDb.Inventory.money(cid) end) || %{}

    if Enum.all?(totals, fn {c, a} -> Map.get(money, c, 0) >= a end) do
      result =
        BezgelorDb.WriteBehind.transaction(cid, fn ->
          {rewards, changes} =
            BezgelorWorld.Vendor.stage_currency(
              cid,
              Enum.map(totals, fn {c, a} -> {c, -a} end)
            )

          case write.() do
            {:ok, value} -> {value, rewards, changes}
            :ok -> {:ok, rewards, changes}
            {:error, reason} -> BezgelorDb.Repo.rollback(reason)
          end
        end)

      case result do
        {:ok, {value, rewards, changes}} ->
          BezgelorWorld.Vendor.publish_currency(cid, changes, reason)
          send_to(ctx.connection, rewards)
          if value == :ok, do: :ok, else: {:ok, value}

        {:error, reason} ->
          Logger.warning("[Housing] write failed: #{inspect(reason, limit: 5)}")
          {:error, 1}
      end
    else
      {:error, 21}
    end
  rescue
    error ->
      Logger.warning("[Housing] write failed: #{Exception.message(error)}")
      {:error, 1}
  end

  defp update_residence(state, r, ctx, attrs, what) do
    case safe_db(fn -> Db.update(r.id, attrs) end) do
      {:ok, _} ->
        r = Residence.update(r, attrs)

        broadcast(state, [%P.ServerHousingResidences{residences: [Residence.packet_residence(r)]}])

        Logger.info(
          "[Housing] #{ctx.character.name} changed residence #{r.id} #{what}: #{inspect(attrs)}"
        )

        put_residence(state, r)

      _ ->
        refuse(ctx, r, 1, "#{what} update (database)")
        state
    end
  end

  # Crate the placed decor matching `filter` (crate all, a plug removed).
  defp crate(state, r, by, filter, how) do
    targets = r |> Residence.placed() |> Enum.reject(&Residence.interior_option?/1) |> Enum.filter(filter)

    {r, crated} =
      Enum.reduce(targets, {r, []}, fn d, {r, acc} ->
        {:ok, r, c} = Residence.crate_decor(r, d.id)
        {r, [c | acc]}
      end)

    {r, freed} = unlink_orphans(r)

    if crated != [] do
      safe_db(fn ->
        Db.update_decor(r.id, Enum.map(crated, &{&1.id, Residence.decor_to_db(&1)}))
      end)

      broadcast(state, P.decor_messages(Enum.map(crated, &Residence.packet_decor(r, &1)) ++ freed))
      Logger.info("[Housing] #{by} crated #{length(crated)} decor in residence #{r.id}")

      Bezgelor.Events.emit(:housing_decor_removed, %{
        residence_id: r.id,
        how: how,
        count: length(crated)
      })
    end

    put_residence(state, r)
  end

  # The decor linked to one that has gone is on its own now (`Residence.unlink_orphans/1`): written, and its packets.
  defp unlink_orphans(r) do
    {r, freed} = Residence.unlink_orphans(r)

    if freed != [],
      do: safe_db(fn -> Db.update_decor(r.id, Enum.map(freed, &{&1.id, Residence.decor_to_db(&1)})) end)

    {r, Enum.map(freed, &Residence.packet_decor(r, &1))}
  end

  # -- privacy --------------------------------------------------------------------------

  defp set_privacy(state, r, level, by) do
    case safe_db(fn -> Db.update(r.id, %{privacy_level: level}) end) do
      {:ok, _} ->
        r = Residence.update(r, %{privacy_level: level})
        Logger.info("[Housing] #{by} set residence #{r.id} privacy to #{level}")

        Bezgelor.Events.emit(:housing_privacy_changed, %{residence_id: r.id, level: level})

        state = put_residence(state, r)

        # The owner's HousingBasics carries the level.
        for {_guid, %{character: %{id: cid}, connection: pid}} <- state.player_info,
            cid == r.owner_id do
          send_to(pid, [
            %P.ServerHousingBasics{residence_id: r.id, privacy_flags: Rules.privacy_flags(level)}
          ])
        end

        remove_unwelcome(state, r)

      _ ->
        state
    end
  end

  # Visitors who may no longer be here (the privacy level or their neighbour
  # status changed) are sent back where they came from. Designed: NexusForever
  # leaves them.
  defp remove_unwelcome(state, r) do
    for {_guid, %{character: %{id: cid, name: name} = character, connection: pid}} <- state.player_info,
        not Rules.may_visit?(r.privacy_level, Residence.relation(r, character)),
        not gm?(cid) do
      Logger.info("[Housing] #{name} may no longer visit residence #{r.id}: sent out")

      send_packets_now(pid, [
        %P.ServerHousingResult{
          residence_id: r.id,
          player_name: name,
          result: Rules.visit_refusal()
        }
      ])

      send_out(pid, :housing_privacy)
    end

    state
  end

  defp send_out(pid, reason),
    do: send(pid, {:run, self(), make_ref(), &BezgelorWorld.Instances.exit_instance(&1, reason)})

  defp gm?(character_id), do: BezgelorWorld.Housing.gm?(character_id)

  # What the players here are to the residence changed: roommates (or a warparty's ranks) gain or lose the
  # right to decorate, and who may no longer be here is sent out.
  defp relations_changed(state, r) do
    for {_guid, %{character: character, connection: pid}} <- state.player_info do
      send_to(pid, [
        %P.ServerHousingOwnership{
          residence_id: r.id,
          ownership: Rules.ownership(Residence.relation(r, character))
        }
      ])
    end

    remove_unwelcome(state, r)
  end

  # -- plugs ----------------------------------------------------------------------------

  defp plug_request(state, r, ctx, plot, %{operation: @plug_place} = request) do
    with %{} = plug <- Data.plug(request.plug_item_id) || {:error, 33},
         :ok <- plug_allowed(request, ctx, plug),
         :ok <- Rules.plug_fits?(plot, plug),
         :ok <- if(request[:free], do: :ok, else: Rules.new_plug?(plot, plug)),
         {:ok, charges} <- plug_charges(r, request, Plugs.cost(plug)) do
      build_ms = Rules.build_ms(plug)
      build_state = if build_ms > 0, do: Rules.build_starting(), else: Rules.build_complete()

      attrs = %{
        plug_item_id: plug.id,
        plug_facing: placed_facing(r, request),
        build_state: build_state,
        upkeep_expires_at: if(build_ms > 0, do: nil, else: HousingPlugs.new_expiry(plug, DateTime.utc_now()))
      }

      pay = {Map.put(ctx, :source, plug_source(request, ctx, plug)), charges, :place}

      case set_plot(state, r, plot.index, attrs, ctx.character.name, pay) do
        {:ok, state} ->
          if build_ms > 0, do: schedule_build(state, plot.index, build_ms), else: state

        {:error, code, state} ->
          refuse(ctx, r, code, "plug #{request.plug_item_id} on plot #{plot.index}")
          state
      end
    else
      {:error, code} ->
        refuse(ctx, r, code, "plug #{request.plug_item_id} on plot #{plot.index}")
        state
    end
  end

  defp plug_request(state, r, ctx, plot, %{operation: @plug_remove}) do
    # The house plot falls back to the Construction Yard (designed).
    plug = if plot.index == 0, do: Rules.construction_yard(), else: 0
    state = crate(state, r, ctx.character.name, &(&1.plot_index == plot.index), :plug_removed)
    r = residence(state)

    broadcast(state, [
      %P.ServerHousingCrateAllDecorOnPlot{residence_id: r.id, plot_index: plot.index}
    ])

    build_state = if plug > 0, do: Rules.build_complete(), else: 0

    set_plot(
      state,
      r,
      plot.index,
      %{plug_item_id: plug, build_state: build_state, upkeep_expires_at: nil},
      ctx.character.name
    )
  end

  # Repair (the client's Repair button on a plug that ran out of upkeep): pay its
  # upkeep cost and start a new period.
  defp plug_request(state, r, ctx, plot, %{operation: @plug_repair} = request) do
    now = DateTime.utc_now()

    with %{} = plug <- (plot.plug_item_id > 0 && Data.plug(plot.plug_item_id)) || {:error, 33},
         true <- Plugs.upkeep(plug) != nil || {:error, 35},
         true <- HousingPlugs.decayed?(plot, now) || {:error, 35},
         {:ok, charges} <- plug_charges(r, request, Plugs.upkeep_cost(plug)) do
      attrs = %{upkeep_expires_at: HousingPlugs.new_expiry(plug, now)}

      case set_plot(state, r, plot.index, attrs, ctx.character.name, {ctx, charges, :repair}) do
        {:ok, state} ->
          Logger.info("[Housing] #{ctx.character.name} repaired plug #{plug.id} on plot #{plot.index} of residence #{r.id}")

          Bezgelor.Events.emit(:housing_plug_repaired, %{
            residence_id: r.id,
            character_id: ctx.character.id,
            plug_item_id: plug.id,
            plot: plot.index
          })

          :telemetry.execute([:bezgelor, :housing, :plug], %{count: 1}, %{action: :repair})
          state

        {:error, code, state} ->
          refuse(ctx, r, code, "repair of plug #{plug.id} on plot #{plot.index}")
          state
      end
    else
      {:error, code} ->
        refuse(ctx, r, code, "repair of the plug on plot #{plot.index}")
        state
    end
  end

  defp plug_request(state, r, ctx, plot, request) do
    # Repair (4) and anything else: plug upkeep isn't kept (stub).
    Logger.info(
      "[Housing] #{ctx.character.name} plug operation #{request.operation} on plot #{plot.index} ignored"
    )

    send_to(ctx.connection, [
      %P.ServerHousingPlots{residence_id: r.id, plots: Residence.packet_plots(r)}
    ])

    state
  end

  # (A warplot's plugs can't be turned: `plug_facing/3`.)
  defp placed_facing(%{guild_owner_id: id}, _request) when is_integer(id), do: Warplots.Rules.facing()
  defp placed_facing(_r, request), do: Rules.facing(request.plug_facing)

  # Who may change a plot's plug: the owner, or, in a warplot, the ranks the warparty gave it to
  # (`Warplots.Rules.may_plug/3`: the GM commands' are not asked).
  defp may_plug(%{relation: {:warparty, _}} = ctx, plot, request) do
    if Map.get(request, :free, false),
      do: Warplots.Rules.may_plug(:gm, plot, request.operation),
      else: with(:ok <- Warplots.Rules.may_plug(ctx.relation, plot, request.operation), do: not_queued(ctx))
  end

  defp may_plug(ctx, _plot, _request), do: if(Rules.may_manage?(ctx.relation), do: :ok, else: {:error, 14})

  # (No change while the warparty is queued for a battle or fights one: the battle has a copy of the plots.)
  defp not_queued(ctx) do
    case Warplots.warparty(ctx.character.id) do
      %{id: id} -> if(Warplots.busy?(id), do: {:error, 14}, else: :ok)
      _ -> :ok
    end
  end

  # Who puts a plug there, for `housing.plug_placed`: the owner, a GM command, or a warparty's member in its warplot (no
  # home of theirs). The Construction Yard is an empty house plot, not a plug the owner placed.
  defp plug_source(%{free: true}, _ctx, _plug), do: :gm
  defp plug_source(_request, %{relation: {:warparty, _}}, _plug), do: :warparty
  defp plug_source(_request, _ctx, plug), do: if(plug.id == Rules.construction_yard(), do: :empty, else: :owner)

  defp placed_by({%{source: source, character: %{id: id}}, _charges, :place}), do: %{source: source, character_id: id}
  defp placed_by(_pay), do: %{source: :empty}

  # The different plugs the owner has placed, with this one: what the achievements about plugs count, so removing and
  # placing the same one again adds nothing.
  defp owner_placed(r, attrs, pay) do
    placed = Map.get(r, :placed_plugs) || []
    if placed_by(pay).source == :owner, do: Enum.uniq(placed ++ [attrs.plug_item_id]), else: placed
  end

  # The level, faction, achievement or kit the plug asks for (not of the GM commands).
  defp plug_allowed(%{free: true}, _ctx, _plug), do: :ok
  defp plug_allowed(_request, ctx, plug), do: Rules.plug_allowed?(plug, facts(ctx))

  # What a plug costs, from the client's contributions (or, for the GM commands
  # and scripts, `free: true`).
  defp plug_charges(_r, %{free: true}, _slots), do: {:ok, %{money: %{}, items: %{}}}

  defp plug_charges(r, request, slots) do
    {coins, slots} = if Warplots.warplot?(r), do: Warplots.Rules.war_coins(slots), else: {0, slots}

    case Plugs.charges(slots, Map.get(request, :contributions)) do
      {:ok, charges} when coins > 0 -> {:ok, Map.put(charges, :war_coins, coins)}
      {:ok, charges} -> {:ok, charges}
      {:error, :war_coins} -> {:error, 32}
      {:error, :short} -> {:error, 34}
    end
  end

  # `pay`: `{ctx, charges, :place | :repair}` takes the plug's price in the same
  # transaction as the write and returns `{:ok, state}` or `{:error, code,
  # state}`; without it the state comes back alone.
  defp set_plot(state, r, index, attrs, by, pay \\ nil) do
    old = r.plots[index]
    placed = owner_placed(r, attrs, pay)

    case write_plot(r, index, attrs, placed, pay) do
      :ok ->
        r = r |> Residence.put_plot(index, attrs) |> Residence.update(%{placed_plugs: placed})
        plot = r.plots[index]

        swap =
          if old.plug_item_id > 0, do: [%ServerEntityDestroy{guid: plug_guid(index)}], else: []

        created = if plot.plug_item_id > 0, do: List.wrap(plug_entity(r, index, plot)), else: []

        # (Whoever loses the floor under them is put out below, and sent all of the residence as they arrive.)
        broadcast(
          state,
          losing_floor(state, r, index),
          house_changed(r, index, old) ++
          [
            %P.ServerHousingPlots{residence_id: r.id, plots: Residence.packet_plots(r)},
            %P.ServerHousingBuildState{
              residence_id: r.id,
              plot_index: index,
              state: plot.build_state
            }
          ] ++ swap ++ created
        )

        Logger.info("[Housing] #{by} set plot #{index} of residence #{r.id}: #{inspect(attrs)}")

        cond do
          plot.plug_item_id > 0 and plot.plug_item_id != old.plug_item_id ->
            Bezgelor.Events.emit(
              :housing_plug_placed,
              Map.merge(placed_by(pay), %{
                residence_id: r.id,
                plug_item_id: plot.plug_item_id,
                plot: index,
                facing: plot.plug_facing,
                different: length(placed)
              })
            )

          plot.plug_item_id != old.plug_item_id ->
            Bezgelor.Events.emit(:housing_plug_removed, %{
              residence_id: r.id,
              plug_item_id: old.plug_item_id,
              plot: index
            })

          true ->
            :ok
        end

        state =
          state
          |> put_residence(r)
          |> HousingPlugs.replanted(index, old.plug_item_id)
          |> HousingPlugs.plot_changed(index)
          |> house_replaced(r, index, old)

        if pay, do: {:ok, state}, else: state

      {:error, code} ->
        if pay, do: {:error, code, state}, else: state
    end
  end

  # A new house plug brings its own HousingResidenceInfo row and default parts:
  # the residence goes out again, ahead of the plots, so that the client has
  # them when the house finishes building (0x1405a9a00 attaches them then). Sent
  # after the plots it would reach a house still building, which the client
  # completes at once (0x1405abf80).
  defp house_changed(r, 0, %{plug_item_id: old}) do
    if old != r.plots[0].plug_item_id,
      do: [%P.ServerHousingResidences{residences: [Residence.packet_residence(r)]}],
      else: []
  end

  defp house_changed(_r, _index, _old), do: []

  # The players in the house, or in the room of the plug, that a change of plot `index` takes away. Their client
  # must not be told while they are in it: it takes the floor away at once, the player falls out of the world, and
  # its camera stays behind (`BezgelorProtocol.FixedCamera`).
  defp losing_floor(state, r, 0), do: HousingDoors.inside(state, r)
  defp losing_floor(state, r, _index), do: HousingPlugs.losing_room(state, r)

  # The house's entity was replaced, and its interior with it: whoever is inside has no floor any more.
  # Another house has its doors elsewhere, even when it has the same door decor, and the decor on its plot is
  # where its building is (`Rules.decor_axes/2`).
  defp house_replaced(state, r, 0, old) do
    HousingDoors.put_out(state, r)

    if old.plug_item_id != r.plots[0].plug_item_id,
      do: state |> HousingDoors.clear() |> HousingProps.reconcile(),
      else: state
  end

  defp house_replaced(state, _r, _index, _old), do: state

  defp write_plot(r, index, attrs, _placed, nil) do
    case safe_db(fn -> Db.put_plot(r.id, index, attrs) end) do
      :ok -> :ok
      _ -> {:error, 1}
    end
  end

  defp write_plot(r, index, attrs, placed, {ctx, charges, what}) do
    write = fn -> with :ok <- Db.put_plot(r.id, index, attrs), do: write_placed(r, placed) end

    case charge_plug(r, ctx.character.id, charges, write, what) do
      {:ok, _value, packets} ->
        send_to(ctx.connection, packets)
        plug_id = Map.get(attrs, :plug_item_id) || r.plots[index].plug_item_id

        Bezgelor.Events.emit(:housing_plug_paid, %{
          character_id: ctx.character.id,
          residence_id: r.id,
          plug_item_id: plug_id,
          plot: index,
          what: what,
          credits: Map.get(charges.money, 1, 0),
          renown: Map.get(charges.money, 2, 0),
          items: Enum.map(charges.items, &Tuple.to_list/1)
        })

        :telemetry.execute([:bezgelor, :housing, :plug], %{count: 1}, %{action: what})
        :ok

      {:error, :cannot_afford} ->
        {:error, 34}

      {:error, reason} ->
        Logger.warning("[Housing] plug write failed: #{inspect(reason, limit: 5)}")
        {:error, 1}
    end
  end

  # (War Coins are the warparty's, not the member's.)
  defp charge_plug(%{guild_owner_id: guild_id}, character_id, %{war_coins: _} = charges, write, what),
    do: Warplots.charge(guild_id, character_id, charges, write, what)

  defp charge_plug(_r, character_id, charges, write, what), do: PlugPayment.charge(character_id, charges, write, what)

  defp write_placed(r, placed) do
    if placed == (Map.get(r, :placed_plugs) || []),
      do: :ok,
      else: with({:ok, _} <- Db.update(r.id, %{placed_plugs: placed}), do: :ok)
  end

  defp schedule_build(state, index, ms) do
    h = state.housing
    if ref = h.builds[index], do: Process.cancel_timer(ref)
    ref = Process.send_after(self(), {:housing, {:build_done, index}}, ms)
    %{state | housing: %{h | builds: Map.put(h.builds, index, ref)}}
  end

  @doc "A zone message for housing (`{:housing, msg}`): a plug build finished."
  @spec info(map(), term()) :: map()
  def info(state, {:build_done, index}) do
    with %{} = r <- residence(state),
         %{build_state: s} when s == 3 <- r.plots[index] do
      state = %{
        state
        | housing: %{state.housing | builds: Map.delete(state.housing.builds, index)}
      }

      attrs = %{
        build_state: Rules.build_complete(),
        upkeep_expires_at: HousingPlugs.new_expiry(Data.plug(r.plots[index].plug_item_id), DateTime.utc_now())
      }

      set_plot(state, r, index, attrs, "build")
    else
      _ -> state
    end
  end

  # A plug's upkeep may have run out (Zone.HousingPlugs).
  def info(state, {:decay, index, plug}) do
    below = if r = residence(state), do: HousingPlugs.losing_room(state, r), else: []

    case HousingPlugs.decay_due(state, index, plug) do
      {:decayed, state} ->
        r = residence(state)

        broadcast(state, below, [
          %P.ServerHousingPlots{residence_id: r.id, plots: Residence.packet_plots(r)}
        ])

        Bezgelor.Events.emit(:housing_plug_decayed, %{residence_id: r.id, plug_item_id: plug, plot: index})
        :telemetry.execute([:bezgelor, :housing, :plug], %{count: 1}, %{action: :decay})
        state

      {_, state} ->
        state
    end
  end

  # A member of the warplot's warparty left, or a rank's permissions changed (`BezgelorWorld.Warplots`).
  def info(state, {:warparty_changed, guild_id}) do
    case residence(state) do
      %{guild_owner_id: ^guild_id} = r -> relations_changed(state, r)
      _ -> state
    end
  end

  # The warplot's warparty queued for a battle (`Warplots.queued/1`): its players go back to where they came from.
  def info(state, {:warparty_queued, guild_id}) do
    with %{guild_owner_id: ^guild_id} <- residence(state) do
      for {_guid, %{character: %{id: cid}, connection: pid}} <- state.player_info, not gm?(cid) do
        send_packets_now(pid, [BezgelorProtocol.Packets.World.Chat.ServerChat.system(Warplots.refusal(:queued))])
        send_out(pid, :warparty_queued)
      end
    end

    state
  end

  def info(state, :interior_tick), do: HousingBuffs.tick(state)
  def info(state, _msg), do: state

  # -- recall to house --------------------------------------------------------------------

  @doc """
  Recall - House's HousingTeleport effect ran for player `guid` (in any zone):
  its connection teleports it to its residence's entrance. Without a residence
  (or while dead) it stays and is told.
  """
  @spec recall(map(), non_neg_integer()) :: :ok
  def recall(state, guid) do
    with %{character: %{id: cid, name: name}, connection: connection} = info <-
           state.player_info[guid] do
      case if(info[:ghost],
             do: {:error, :dead},
             else: BezgelorWorld.Housing.house_destination(cid)
           ) do
        {:ok, location} ->
          Logger.info("[Housing] #{name} recalls to their residence")
          send(connection, {:teleport_to, location})

        {:error, reason} ->
          Logger.warning("[Housing] #{name}: recall to house refused (#{reason})")

          send_to(connection, [
            BezgelorProtocol.Packets.World.Chat.ServerChat.system(
              "You don't have a residence to recall to."
            )
          ])
      end
    end

    :ok
  end

  @doc """
  EscapeHouse's HousingEscape effect ran for player `guid`: it leaves the
  housing world for where it came from (`Instances.exit_instance/2`).
  """
  @spec escape(map(), non_neg_integer()) :: :ok
  def escape(state, guid) do
    with %{character: %{name: name}, connection: connection} <- state.player_info[guid] do
      Logger.info("[Housing] #{name} escapes the residence")

      send(
        connection,
        {:run, self(), make_ref(), &BezgelorWorld.Instances.exit_instance(&1, :housing_escape)}
      )
    end

    :ok
  end

  # -- calls (connections, the admin portal) -------------------------------------------

  @doc """
  A synchronous housing request: `:snapshot`, `:summary`, `{:grant_decor,
  decor_info_id, count}`, `{:remove_decor, decor_id}`, `{:reset, opts}`,
  `{:privacy, level}` (the owner, from anywhere), `:neighbours_changed`,
  `{:add_item_decor, character_id, decor_info_id}`.
  """
  @spec call(map(), term()) :: {term(), map()}
  def call(state, request) do
    case residence(state) do
      nil when request == :snapshot -> {{:ok, snapshot(state)}, state}
      nil -> {{:error, :not_a_residence}, state}
      r -> with {reply, state} <- do_call(state, r, request), do: {reply, reconcile_props(state, r.decor)}
    end
  end

  defp do_call(state, _r, :snapshot), do: {{:ok, snapshot(state)}, state}

  # The harvest nodes the zone holds for a plot, the interior buffs of the players inside
  # and the usable-decor units (the portal's inspector and the tests).
  defp do_call(state, _r, {:plug_nodes, index}) do
    nodes =
      for %{entity: e, spawn_def: %{housing: h} = spawn_def} <- HousingPlugs.nodes(state, index),
          do: %{guid: e.guid, creature_id: e.creature_id, position: e.position, plug_item_id: h.plug_id, kind: h.kind, spawn_def: spawn_def}

    {{:ok, nodes}, state}
  end

  # A GM repair: the plug's upkeep starts over without its cost (Housing.Admin.repair_plug/2).
  defp do_call(state, r, {:admin_repair, index}) do
    with %{plug_item_id: plug} when plug > 0 <- r.plots[index],
         %{} = row <- Data.plug(plug),
         at when not is_nil(at) <- HousingPlugs.new_expiry(row, DateTime.utc_now()) do
      state = set_plot(state, r, index, %{upkeep_expires_at: at}, "admin")
      Bezgelor.Events.emit(:housing_plug_repaired, %{residence_id: r.id, plug_item_id: plug, plot: index, admin: true})
      {:ok, state}
    else
      _ -> {{:error, :no_upkeep}, state}
    end
  end

  defp do_call(state, _r, :interior), do: {{:ok, Map.get(state.housing, :buffs, %{})}, state}

  defp do_call(state, _r, :props) do
    {{:ok, Map.new(Map.get(state.housing, :props, %{}), fn {decor, p} -> {decor, p.guid} end)}, state}
  end

  defp do_call(state, r, :summary) do
    summary = %{
      id: r.id,
      name: r.name,
      owner_id: r.owner_id,
      owner_name: r.owner_name,
      privacy_level: r.privacy_level,
      placed: length(Residence.placed(r)),
      crated: length(Residence.crated(r)),
      plots: Residence.packet_plots(r),
      players:
        for(
          {_g, %{character: %{id: id, name: name}}} <- state.player_info,
          do: %{id: id, name: name}
        )
    }

    {{:ok, summary}, state}
  end

  defp do_call(state, r, {:grant_decor, decor_info_id, count}) do
    case grant(r, decor_info_id, count) do
      {:ok, r, decor} ->
        broadcast(state, P.decor_messages(Enum.map(decor, &Residence.packet_decor(r, &1))))
        {{:ok, length(decor)}, put_residence(state, r)}

      error ->
        {error, state}
    end
  end

  defp do_call(state, r, {:remove_decor, decor_id}) do
    case Residence.delete_decor(r, decor_id) do
      {:ok, r2} ->
        safe_db(fn -> Db.delete_decor(r.id, [decor_id]) end)
        {r2, freed} = unlink_orphans(r2)
        broadcast(state, P.decor_messages([Residence.packet_decor_deleted(r, decor_id) | freed]))
        Bezgelor.Events.emit(:housing_decor_removed, %{residence_id: r.id, how: :admin, count: 1})
        {:ok, put_residence(state, r2)}

      {:error, _} ->
        {{:error, :not_found}, state}
    end
  end

  defp do_call(state, r, {:reset, opts}) do
    case BezgelorWorld.Housing.reset_rows(r.id, r.owner_name, opts) do
      :ok ->
        new = r.id |> Db.load() |> Residence.from_db()

        gone =
          for {id, _} <- r.decor,
              not Map.has_key?(new.decor, id),
              do: Residence.packet_decor_deleted(new, id)

        destroy =
          for {i, p} <- r.plots, p.plug_item_id > 0, do: %ServerEntityDestroy{guid: plug_guid(i)}

        broadcast(
          state,
          HousingDoors.inside(state, new),
          [
            %P.ServerHousingResidences{residences: [Residence.packet_residence(new)]},
            %P.ServerHousingPlots{residence_id: new.id, plots: Residence.packet_plots(new)}
          ] ++
            P.decor_messages(gone ++ Residence.packet_decor_list(new)) ++
            destroy ++ plug_entities(new)
        )

        HousingDoors.put_out(state, new)
        for {_index, ref} <- state.housing.builds, do: Process.cancel_timer(ref)
        state = put_in(state.housing.builds, %{}) |> put_residence(new) |> HousingDoors.clear()
        {:ok, Enum.reduce(Map.keys(new.plots), state, &HousingPlugs.plot_changed(&2, &1))}

      error ->
        {error, state}
    end
  end

  defp do_call(state, r, {:privacy, level}) do
    if Rules.privacy_level?(level),
      do: {:ok, set_privacy(state, r, level, "owner")},
      else: {{:error, :invalid_level}, state}
  end

  defp do_call(state, r, {:rename, name, by}) do
    case safe_db(fn -> Db.update(r.id, %{name: name}) end) do
      {:ok, _} ->
        r = Residence.update(r, %{name: name})

        broadcast(state, [%P.ServerHousingResidences{residences: [Residence.packet_residence(r)]}])

        Logger.info("[Housing] #{by} renamed residence #{r.id} to #{inspect(name)}")
        Bezgelor.Events.emit(:housing_renamed, %{character_id: r.owner_id, residence_id: r.id})
        {:ok, put_residence(state, r)}

      _ ->
        {{:error, :database}, state}
    end
  end

  defp do_call(state, r, :neighbours_changed) do
    r = Residence.put_neighbours(r, safe_db(fn -> Db.neighbours(r.id) end) || [])
    {:ok, state |> put_residence(r) |> relations_changed(r)}
  end

  defp do_call(state, r, {:add_item_decor, decor_info_id}) do
    case grant(r, decor_info_id, 1) do
      {:ok, r, decor} ->
        broadcast(state, P.decor_messages(Enum.map(decor, &Residence.packet_decor(r, &1))))
        {{:ok, 1}, put_residence(state, r)}

      error ->
        {error, state}
    end
  end

  defp do_call(state, _r, request), do: {{:error, {:unknown, request}}, state}

  # New crated decor (a GM grant, an item put in the crate; NexusForever
  # ResidenceManager.DecorCreate).
  defp grant(r, decor_info_id, count) do
    cond do
      Data.decor(decor_info_id) == nil ->
        {:error, :unknown_decor}

      Rules.over_owned?(r, map_size(r.decor) + count) ->
        {:error, :crate_full}

      true ->
        attrs = List.duplicate(Residence.decor_to_db(Residence.new_crated(decor_info_id)), count)

        case safe_db(fn -> Db.insert_decor(r.id, attrs) end) do
          {:ok, rows} ->
            decor = Enum.map(rows, &Residence.decor_from_db/1)

            Logger.info(
              "[Housing] #{count} x decor #{decor_info_id} added to the crate of residence #{r.id}"
            )

            {:ok, Enum.reduce(decor, r, &Residence.put_decor(&2, &1)), decor}

          _ ->
            {:error, :database}
        end
    end
  end

  # -- plumbing -------------------------------------------------------------------------

  defp put_residence(state, r), do: %{state | housing: %{state.housing | residence: r}}

  # A refused request: ServerHousingResult to the player, with the reason logged. For a dressed mannequin its
  # code (Decor_CannotModifyDecor, Decor_CannotDeleteDecor) doesn't say why, and the client's own window for it
  # opens on a result this client build doesn't have: the window's text is shown as well.
  defp refuse(ctx, r, {:dressed, code}, what) do
    refuse(ctx, r, code, "#{what} (dressed)")
    send_to(ctx.connection, [ServerStoryPanelCustomShow.new(:urgent, Mannequins.dressed_text())])
    true
  end

  defp refuse(ctx, r, code, what) do
    Logger.warning(
      "[Housing] #{ctx.character.name} refused in residence #{r.id}: #{what} (result #{code})"
    )

    Bezgelor.Events.emit(:housing_refused, %{
      character_id: ctx.character.id,
      residence_id: r.id,
      result: code
    })

    send_to(ctx.connection, [
      %P.ServerHousingResult{residence_id: r.id, player_name: ctx.character.name, result: code}
    ])

    true
  end

  # The client already moved the decor it asked about: tell it where it really is.
  defp resync(_ctx, _r, []), do: :ok

  defp resync(ctx, r, entries) do
    decor = for e <- entries, d = Map.get(r.decor, e.id), do: Residence.packet_decor(r, d)
    if decor != [], do: send_to(ctx.connection, HousingProps.as_seen(r, P.decor_messages(decor)))
    :ok
  end

  defp broadcast(state, except \\ [], packets) do
    encoded = residence(state) |> HousingProps.as_seen(packets) |> Enum.map(&encode/1)

    for {guid, %{connection: pid}} <- state.player_info,
        guid not in except,
        {opcode, payload} <- encoded do
      Connection.send_packet(pid, opcode, payload)
    end

    :ok
  end

  defp send_to(pid, packets) do
    for packet <- packets,
        {opcode, payload} = encode(packet),
        do: Connection.send_packet(pid, opcode, payload)

    :ok
  end

  defp send_packets_now(pid, packets), do: send_to(pid, packets)

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end

  defp safe_db(fun) do
    fun.()
  rescue
    error ->
      Logger.warning("[Housing] database: #{Exception.message(error)}")
      nil
  catch
    :exit, reason ->
      Logger.warning("[Housing] database: #{inspect(reason, limit: 5)}")
      nil
  end
end
