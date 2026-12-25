defmodule BezgelorWorld.Zone.HousingPlugs do
  @moduledoc """
  What a residence's plugs do while the zone runs (called from
  `Zone.HousingHooks` and `Zone.Harvest`; the pure rules are
  `BezgelorWorld.Housing.Plugs`, the payment `Housing.PlugPayment`).

  ## Harvest nodes

  A finished, undecayed mining, relic, thicket or garden plug has its
  HarvestUnit nodes in the zone (`sync/1` spawns and removes them as the plots
  change). They are ordinary harvest nodes (`Zone.Harvest`): the same
  tradeskill gate, yield, loot pinatas and XP, the same 3 to 5 minute respawn.
  The residence adds two rules, both through `Zone.Harvest`'s hooks:

    * who may harvest (`permit/3`): the owner, roommates and neighbours, never
      a plain visitor; the garden split "owner only" shuts neighbours out;
    * the neighbour split (`harvested/5`): a neighbour's yield is divided by the
      residence's harvest or garden split (`Housing.Plugs.owner_share/2`); the
      owner's part is mailed to the owner and the harvester is shown
      ServerHousingHarvestItemsSentToOwner (0x04FE).

  ## Units on the cell's props

  A finished plug whose cell draws a prop the player uses stands its units on
  them (`Housing.Plugs.prop_unit_spawns/6`), spawned and removed with the plot's
  nodes by `sync/1`: the Crafting Kiosk's and the BBQ Pit's crafting stations,
  near which the client offers its crafting windows and the server's craft
  check (`BezgelorWorld.Crafting`) accepts them, the Wishing Well, the Vending
  Machine's vendor, the Storage Unit's bank and the Training Grounds' dummy.

  ## Decay

  A plug with upkeep (`Housing.Plugs.upkeep/1`) runs until its plot's
  `upkeep_expires_at`. A timer per plot fires then: the plug's nodes go and the
  client sees `upkeep_time` 0 (its Repair). Paying the upkeep cost (the plug
  update's Repair operation) starts a new period.

  ## Challenges

  A plug with challenges (`BezgelorWorld.Housing.PlugChallenges`: Prospector Plot, Moonshiner
  Cabin, ...) makes its plot their area (`challenges_at/2`, read by `Zone.PlayerChallenges`) and
  stands their units on it (`sync_challenge_units/2`); the minigames are the units' scripts
  (`BezgelorWorld.Scripts.Housing`).

  The state lives under `state.housing` (`nodes`: plot index => `{plug id, generation}` whose
  nodes were spawned; `decays`: plot index => timer; `challenge_plots`, `challenge_units`: plot
  index => `{{plug, world}, unit ids}`).
  """

  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.Housing.{PlugChallenges, Plugs, Residence, Rules}
  alias BezgelorWorld.Zone.{Creatures, Lifts, Platforms, ScriptHooks, VisibilityGates}

  require Logger

  # BuildState of a finished plug (4; see Housing.Rules).
  @build_complete BezgelorWorld.Housing.Rules.build_complete()
  # Process.send_after takes at most 2^32 ms (49 days); longer waits re-check daily.
  @max_wait_ms 86_400_000

  # -- sync -----------------------------------------------------------------------------

  @doc "The zone loaded its residence: spawn the nodes, arm the decay timers."
  @spec loaded(map()) :: map()
  def loaded(%{housing: %{residence: _}} = state), do: state |> start_upkeep() |> sync() |> restore_garden() |> arm_all()
  def loaded(state), do: state

  # A finished plug with upkeep that has no expiry yet (placed before upkeep
  # existed, or by the portal) starts its first period now.
  defp start_upkeep(%{housing: %{residence: r}} = state) do
    now = DateTime.utc_now()

    Enum.reduce(r.plots, state, fn
      {index, %{plug_item_id: plug, build_state: @build_complete, upkeep_expires_at: nil}}, st when plug > 0 ->
        case new_expiry(Data.plug(plug), now) do
          nil ->
            st

          at ->
            _ = safe_put(r.id, index, %{upkeep_expires_at: at})
            put_in(st.housing[:residence], Residence.put_plot(st.housing.residence, index, %{upkeep_expires_at: at}))
        end

      _, st ->
        st
    end)
  end

  defp safe_put(residence_id, index, attrs) do
    BezgelorDb.Housing.put_plot(residence_id, index, attrs)
  rescue
    _ -> :error
  end

  @doc "Plot `index` changed (a plug placed, finished, removed, repaired or decayed)."
  @spec plot_changed(map(), non_neg_integer()) :: map()
  def plot_changed(%{housing: %{residence: _}} = state, index), do: state |> sync() |> arm(index)
  def plot_changed(state, _index), do: state

  @doc """
  Bring the zone's nodes in line with the plots: nodes of plugs that are gone,
  decayed or changed are removed; a harvest plug with no nodes yet gets them.
  """
  @spec sync(map()) :: map()
  def sync(%{housing: %{residence: r}} = state) do
    now = DateTime.utc_now()
    wanted = wanted(r, now)
    have = Map.get(state.housing, :nodes, %{})

    removed = for {index, {plug, _gen}} <- have, Map.get(wanted, index) != plug, do: index
    kept = Map.drop(have, removed)
    added = for {index, plug} <- wanted, not Map.has_key?(kept, index), do: {index, plug}

    state = Enum.reduce(removed, state, &despawn(&2, &1))

    {state, spawned} =
      Enum.reduce(added, {state, %{}}, fn {index, plug}, {st, acc} ->
        # A generation per spawn: a respawn timer of an earlier plug on this plot finds another one.
        gen = System.unique_integer([:positive])
        {spawn_nodes(st, r, index, plug, gen), Map.put(acc, index, {plug, gen})}
      end)

    state = put_in(state.housing[:nodes], Map.merge(kept, spawned))
    # (The Rocket Platform's elevator, the Ferris Wheel's cars.)
    state =
      if removed == [] and added == [],
        do: state,
        else: state |> Lifts.refresh() |> Platforms.refresh(System.monotonic_time(:millisecond)) |> refresh_gates()

    sync_challenge_plots(state)
  end

  def sync(state), do: state

  # The units only some steps of a quest show (the Corrupted Laboratory's): the zone indexed its creatures
  # before the plug's came. Its own message then takes them from the view of the players here, or gives them back.
  # A placed decor's unit has no such rule here (the Shade's Eve candy bowls'): it is seen with its decor.
  defp refresh_gates(%{zone_creatures: %{creatures: creatures}} = state) do
    ruled = Map.reject(creatures, fn {_, c} -> match?(%{spawn_def: %{housing: %{decor: _}}}, c) end)
    gates = VisibilityGates.index(%{creatures: ruled})
    checklist = VisibilityGates.checklist_index(%{creatures: ruled})

    if gates != Map.get(state, :visibility_gates, %{}) or checklist != Map.get(state, :checklist_gates, %{}),
      do: send(self(), :housing_plug_gates)

    Map.merge(state, %{visibility_gates: gates, checklist_gates: checklist})
  end

  # plot index => plug id of the plots that should have nodes (or a prop unit) now.
  defp wanted(r, now) do
    for {index, %{plug_item_id: plug, build_state: @build_complete} = plot} <- r.plots,
        Plugs.harvest(plug) != nil or Plugs.prop_units(plug, facing(plot)) != [],
        not decayed?(plot, now),
        into: %{},
        do: {index, plug}
  end

  @doc "Has the plot's plug run out of upkeep (a plug without upkeep never does)?"
  @spec decayed?(map(), DateTime.t()) :: boolean()
  def decayed?(%{plug_item_id: plug, upkeep_expires_at: %DateTime{} = at}, now) when plug > 0 do
    Plugs.upkeep(Data.plug(plug)) != nil and DateTime.compare(at, now) != :gt
  end

  def decayed?(_plot, _now), do: false

  defp spawn_nodes(state, r, index, plug, gen) do
    anchor = Plugs.anchor(r.property_info_id, index)

    {guids, creatures} =
      Enum.reduce(node_spawns(r, index, plug, gen, anchor), {[], state.zone_creatures}, fn spawn_def, {guids, cs} ->
        case spawn_node(cs, spawn_def) do
          {{:ok, guid}, cs} ->
            {[guid | guids], cs}

          {{:error, reason}, cs} ->
            Logger.warning("[Housing] harvest node #{spawn_def.creature_id} for plug #{plug} not spawned: #{inspect(reason)}")
            {guids, cs}
        end
      end)

    Logger.info(
      "[Housing] plot #{index} of residence #{r.id}: #{length(guids)} harvest nodes or prop units for plug #{plug}",
      residence_id: r.id
    )

    :telemetry.execute([:bezgelor, :housing, :harvest_nodes], %{count: length(guids)}, %{plug_item_id: plug, plot: index})
    %{state | zone_creatures: creatures}
  end

  # A node and, for a gathering node, the invisible unit on it that carries the Activate spell the client
  # builds the node's "F" prompt from (`Creatures.spawn_harvest_companion/3`). Without it the client offers
  # nothing to press and the node looks dead. The companion is marked with the node's plot, so it goes
  # when the plot's nodes go (`despawn/2`); a gathered node's companion goes with it (`Zone.Harvest`).
  defp spawn_node(cs, %{housing: %{plot: index}} = spawn_def) do
    case Creatures.spawn_dynamic(cs, spawn_def) do
      {{:ok, _guid} = ok, cs} ->
        companion = %{housing: %{plot: index, companion: true}}
        {ok, Creatures.spawn_harvest_companion(cs, spawn_def, companion)}

      error ->
        error
    end
  end

  defp node_spawns(r, index, plug, gen, anchor) do
    socket_id = Plugs.plot_socket_id(r.property_info_id, index)
    nodes = Plugs.node_spawns(r.id, index, plug, anchor, socket_id)
    units = Plugs.prop_unit_spawns(r.id, index, plug, facing(r.plots[index]), anchor, Map.get(r, :owner_level))
    for spawn_def <- nodes ++ Enum.map(units, &at_socket(&1, socket_id)), do: put_in(spawn_def.housing[:gen], gen)
  end

  # A unit that takes over a prop of its plug's cell: the client knows that prop by the plot's world socket too.
  defp at_socket(%{active_prop_id: _} = spawn_def, socket_id), do: Map.put(spawn_def, :socket_id, socket_id)
  defp at_socket(spawn_def, _socket_id), do: spawn_def

  defp facing(plot), do: BezgelorWorld.Housing.Rules.facing(Map.get(plot || %{}, :plug_facing))

  defp despawn(state, index) do
    guids =
      for %{spawn_def: %{housing: %{plot: ^index}}, entity: %{guid: guid}} <- Creatures.list(state.zone_creatures), do: guid

    creatures = Enum.reduce(guids, state.zone_creatures, &Creatures.remove(&2, &1))
    %{state | zone_creatures: creatures}
  end

  @doc "The harvest nodes the zone holds for a plot (their creature states)."
  @spec nodes(map(), non_neg_integer()) :: [map()]
  def nodes(state, index),
    do:
      for(
        %{spawn_def: %{housing: %{plot: ^index} = h}} = c <- Creatures.list(state.zone_creatures),
        not Map.get(h, :companion, false),
        do: c
      )

  @doc "A gathered node comes back (the `{:harvest_respawn, spawn_def}` timer), unless its plug is gone or decayed."
  @spec respawn(map(), map()) :: map()
  def respawn(%{housing: %{residence: r}} = state, %{housing: %{kind: :plant, ground: ground}}) do
    key = garden_key(ground.housing)
    state = if Map.has_key?(r.garden || %{}, key), do: save_garden(state, Map.delete(r.garden, key)), else: state
    respawn(put_in(state.housing[:planted], Map.delete(Map.get(state.housing, :planted, %{}), key)), ground)
  end

  def respawn(state, %{housing: %{plot: index, plug_id: plug} = h} = spawn_def) do
    if get_in(state, [:housing, :nodes, index]) == {plug, Map.get(h, :gen)} do
      {_, creatures} = spawn_node(state.zone_creatures, spawn_def)
      %{state | zone_creatures: creatures}
    else
      state
    end
  end

  def respawn(state, _spawn_def), do: state

  @doc """
  A seed sown on garden ground `ground` (HousingPlantSeed): the ground's residence rules
  who may sow (`permit/3`). The sowing is stored (`garden`, "plot:slot" => [plant, unix s]);
  the plant shows sprouting, adolescent at half its growth time, then harvestable.
  """
  @spec plant(map(), non_neg_integer(), non_neg_integer(), non_neg_integer()) :: map()
  def plant(%{housing: %{residence: r}} = state, planter, ground, plant_id) do
    with %{spawn_def: %{housing: %{kind: :garden} = h} = spawn_def} <- Map.get(state.zone_creatures.creatures, ground),
         key = garden_key(h),
         false <- Map.has_key?(r.garden || %{}, key),
         :ok <- permit(state, planter, spawn_def),
         {_stages, _ms} <- Plugs.plant(plant_id) do
      state = save_garden(state, Map.put(r.garden || %{}, key, [plant_id, System.os_time(:second)]))
      Logger.info("[Housing] plant #{plant_id} sown on #{key} of residence #{r.id}")
      show_plant(state, key, ground)
    else
      _ -> state
    end
  end

  def plant(state, _planter, _ground, _plant_id), do: state

  @doc "A sown plant's next stage is due."
  @spec grown(map(), String.t()) :: map()
  def grown(state, key) do
    case get_in(state, [:housing, :planted, key]) do
      guid when is_integer(guid) -> show_plant(state, key, guid)
      _ -> state
    end
  end

  @doc "The zone loaded its residence: the sown ground shows its plants again."
  @spec restore_garden(map()) :: map()
  def restore_garden(%{housing: %{residence: %{garden: %{} = garden}}} = state) when map_size(garden) > 0 do
    for(%{spawn_def: %{housing: %{kind: :garden} = h}, entity: %{guid: guid}} <- Creatures.list(state.zone_creatures),
        Map.has_key?(garden, garden_key(h)),
        do: {garden_key(h), guid})
    |> Enum.reduce(state, fn {key, guid}, st -> show_plant(st, key, guid) end)
  end

  def restore_garden(state), do: state

  defp garden_key(%{plot: plot, slot: slot}), do: "#{plot}:#{slot}"

  defp save_garden(%{housing: %{residence: r}} = state, garden) do
    BezgelorDb.Housing.update(r.id, %{garden: garden})
    put_in(state.housing.residence, Residence.update(r, %{garden: garden}))
  end

  # Replace the unit on the sown ground with the plant's current stage; arm the next one.
  defp show_plant(%{housing: %{residence: r}} = state, key, guid) do
    with [plant_id, sown] <- Map.get(r.garden || %{}, key),
         {stages, total} <- Plugs.plant(plant_id),
         %{spawn_def: sd} <- Map.get(state.zone_creatures.creatures, guid) do
      ground = Map.get(sd.housing, :ground, sd)
      {stage, next} = Plugs.stage(total, max(System.os_time(:second) - sown, 0) * 1000)
      cs = Creatures.remove(state.zone_creatures, guid)
      {result, cs} = spawn_node(cs, Plugs.grown_spawn(ground, Enum.at(stages, stage), stage))
      if stage < 2, do: Process.send_after(self(), {:housing_plant_grown, key}, max(next, 1_000))

      planted = Map.get(state.housing, :planted, %{})
      planted = if match?({:ok, _}, result), do: Map.put(planted, key, elem(result, 1)), else: Map.delete(planted, key)
      put_in(%{state | zone_creatures: cs}.housing[:planted], planted)
    else
      _ -> state
    end
  end

  # -- challenges -----------------------------------------------------------------------

  # The plots whose plug has challenges (`challenge_plots/1`), kept in `state.housing`; when their
  # units must change, the zone is told (`:housing_challenge_units`, `sync_challenge_units/2`).
  defp sync_challenge_plots(%{housing: %{residence: r}} = state) do
    now = DateTime.utc_now()

    plots =
      for {index, %{plug_item_id: plug, build_state: @build_complete} = plot} <- r.plots,
          plug > 0,
          ids = PlugChallenges.challenges(plug),
          ids != [],
          not decayed?(plot, now),
          world =
            PlugChallenges.plug_world(Data.plug(plug), Rules.facing(Map.get(plot, :plug_facing))),
          area = PlugChallenges.area(Plugs.plot_socket_id(r.property_info_id, index), world),
          area != nil,
          into: %{} do
        {index, %{plug: plug, world: world, area: area, challenges: ids}}
      end

    state = put_in(state.housing[:challenge_plots], plots)
    if wanted_units(state) != unit_keys(state), do: send(self(), :housing_challenge_units)
    state
  end

  @doc """
  The plots of the residence whose plug has challenges (`BezgelorWorld.Housing.PlugChallenges`):
  plot index => `%{plug, world (the plug world drawn for its facing), area, challenges}`, for a
  finished, undecayed plug on a plot with a WorldSocket.
  """
  @spec challenge_plots(map()) :: %{non_neg_integer() => map()}
  def challenge_plots(state), do: get_in(state, [:housing, :challenge_plots]) || %{}

  @doc "The challenges of the plots `position` stands on (their area, `PlugChallenges.inside?/2`): a MapSet."
  @spec challenges_at(map(), {number(), number(), number()} | nil) :: MapSet.t()
  def challenges_at(state, {_, _, _} = position) do
    for {_index, %{area: area, challenges: ids}} <- challenge_plots(state),
        PlugChallenges.inside?(area, position),
        id <- ids,
        into: MapSet.new(),
        do: id
  end

  def challenges_at(_state, _position), do: MapSet.new()

  # plot index => {plug, world} of the plots whose challenge units should stand.
  defp wanted_units(state) do
    for {index, %{plug: plug, world: world, area: area}} <- challenge_plots(state),
        is_integer(world),
        PlugChallenges.layout(world) != [],
        PlugChallenges.upright?(area),
        into: %{},
        do: {index, {plug, world}}
  end

  defp unit_keys(state),
    do:
      Map.new(get_in(state, [:housing, :challenge_units]) || %{}, fn {index, {key, _guids}} ->
        {index, key}
      end)

  @doc """
  Spawn and remove the challenge units of the plots (`PlugChallenges.layout/1`, placed with
  `PlugChallenges.place/2`) as the plots changed: the zone runs it on `:housing_challenge_units`
  with its script effect, so that the units' scripts load (`ScriptHooks.spawn_unit/5`). Each unit's
  `script_data` is `%{plot, plug, area}`.
  """
  @spec sync_challenge_units(map(), function()) :: map()
  def sync_challenge_units(%{housing: %{residence: r}} = state, effect) do
    wanted = wanted_units(state)
    have = get_in(state, [:housing, :challenge_units]) || %{}
    removed = for {index, {key, _guids}} <- have, Map.get(wanted, index) != key, do: index

    state =
      Enum.reduce(removed, state, fn index, st ->
        {_key, guids} = Map.fetch!(have, index)
        Enum.reduce(guids, st, &ScriptHooks.despawn_unit(&2, &1, effect))
      end)

    kept = Map.drop(have, removed)

    {state, added} =
      Enum.reduce(wanted, {state, %{}}, fn {index, {plug, world} = key}, {st, acc} ->
        if Map.has_key?(kept, index) do
          {st, acc}
        else
          area = challenge_plots(st)[index].area
          data = %{plot: index, plug: plug, area: area}

          {st, guids} =
            Enum.reduce(PlugChallenges.layout(world), {st, []}, fn unit, {st, guids} ->
              position = PlugChallenges.place(unit.offset, area)
              opts =
                Map.merge(unit.opts, %{yaw: unit.yaw, keep_height: true, script_data: data})

              case ScriptHooks.spawn_unit(st, unit.creature_id, position, opts, effect) do
                {st, guid} when is_integer(guid) -> {st, [guid | guids]}
                {st, nil} -> {st, guids}
              end
            end)

          Logger.info(
            "[Housing] plot #{index} of residence #{r.id}: #{length(guids)} challenge units for plug #{plug}",
            residence_id: r.id
          )

          {st, Map.put(acc, index, {key, guids})}
        end
      end)

    put_in(state.housing[:challenge_units], Map.merge(kept, added))
  end

  def sync_challenge_units(state, _effect), do: state

  # -- who may harvest, and the split ---------------------------------------------------

  @doc """
  May player `guid` harvest a node of this residence? `:ok` for the owner,
  roommates and neighbours; `{:error, :not_neighbour}` for a visitor and
  `{:error, :owner_only}` for a neighbour at a garden set to owner only.
  """
  @spec permit(map(), non_neg_integer(), map()) :: :ok | {:error, atom()}
  def permit(%{housing: %{residence: r}} = state, guid, %{housing: %{kind: kind}}) do
    case state.player_info[guid] do
      %{character: %{id: cid}} ->
        case Residence.relation(r, cid) do
          :owner ->
            :ok

          :visitor ->
            {:error, :not_neighbour}

          _ ->
            if kind in [:garden, :plant] and Plugs.owner_share(:garden, r.garden_sharing) == :forbidden,
              do: {:error, :owner_only},
              else: :ok
        end

      _ ->
        {:error, :not_here}
    end
  end

  def permit(_state, _guid, _spawn_def), do: :ok

  @doc """
  The yield of a node of this residence, split for the harvester: the drops
  the harvester keeps. The owner's share (a neighbour's harvest only) is mailed
  to the owner and the harvester is told.
  """
  @spec harvested(map(), non_neg_integer(), map(), [map()]) :: [map()]
  def harvested(%{housing: %{residence: r}} = state, guid, %{housing: %{kind: kind, plug_id: plug, plot: plot}}, drops) do
    with %{character: %{id: cid} = character, connection: connection} <- state.player_info[guid],
         true <- cid != r.owner_id,
         percent when is_integer(percent) and percent > 0 <- Plugs.owner_share(split_of(kind), split_value(r, kind)),
         {mine, [_ | _] = owner_items} <- Plugs.split(drops, percent) do
      send_to_owner(r, character, owner_items, plug, plot, percent, connection)
      mine
    else
      _ -> drops
    end
  end

  def harvested(_state, _guid, _spawn_def, drops), do: drops

  defp split_of(kind) when kind in [:garden, :plant], do: :garden
  defp split_of(_), do: :harvest

  defp split_value(r, kind) when kind in [:garden, :plant], do: r.garden_sharing
  defp split_value(r, _), do: r.resource_sharing

  defp send_to_owner(r, character, owner_items, plug, plot, percent, connection) do
    names = Enum.map_join(owner_items, ", ", fn {item, n} -> "#{n} x #{item_name(item)}" end)

    result =
      BezgelorWorld.Mail.send_system(r.owner_id,
        sender: {:name, "Housing"},
        subject: "Harvest from your plot",
        message: "#{character.name} harvested on your plot and sent you your share: #{names}.",
        items: owner_items,
        source: "housing"
      )

    case result do
      {:ok, _mail} ->
        Logger.info("[Housing] #{character.name}'s harvest on plot #{plot} of residence #{r.id}: #{percent}% (#{names}) mailed to the owner",
          residence_id: r.id,
          character_id: character.id
        )

        :telemetry.execute([:bezgelor, :housing, :harvest_shared], %{count: length(owner_items)}, %{plug_item_id: plug, percent: percent})

        Bezgelor.Events.emit(:housing_harvest_shared, %{
          character_id: character.id,
          residence_id: r.id,
          owner_character_id: r.owner_id,
          participant_character_ids: [r.owner_id],
          plug_item_id: plug,
          plot: plot,
          percent: percent,
          items: Enum.map(owner_items, &Tuple.to_list/1)
        })

        packet = %BezgelorProtocol.Packets.World.Housing.ServerHousingHarvestItemsSentToOwner{items: owner_items}
        BezgelorProtocol.Connection.send_packet(connection, packet.__struct__.opcode(), encode(packet))

      {:error, reason} ->
        Logger.warning("[Housing] the owner's share of #{character.name}'s harvest couldn't be mailed: #{inspect(reason)}",
          residence_id: r.id
        )
    end
  end

  defp item_name(item_id), do: BezgelorWorld.Tradeskills.Admin.item_name(item_id)

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, BezgelorProtocol.PacketWriter.new())
    BezgelorProtocol.PacketWriter.to_binary(writer)
  end

  # -- decay timers ---------------------------------------------------------------------

  defp arm_all(%{housing: %{residence: r}} = state),
    do: Enum.reduce(Map.keys(r.plots), state, &arm(&2, &1))

  # (Re)arm plot `index`'s decay timer for its plug's expiry.
  defp arm(%{housing: %{residence: r} = h} = state, index) do
    if ref = get_in(h, [Access.key(:decays, %{}), index]), do: Process.cancel_timer(ref)
    decays = Map.delete(Map.get(h, :decays, %{}), index)

    plot = r.plots[index]

    decays =
      case plot do
        %{plug_item_id: plug, build_state: @build_complete, upkeep_expires_at: %DateTime{} = at} when plug > 0 ->
          if Plugs.upkeep(Data.plug(plug)) do
            ms = DateTime.diff(at, DateTime.utc_now(), :millisecond)
            Map.put(decays, index, Process.send_after(self(), {:housing, {:decay, index, plug}}, ms |> max(0) |> min(@max_wait_ms)))
          else
            decays
          end

        _ ->
          decays
      end

    put_in(state.housing[:decays], decays)
  end

  @doc """
  The decay timer of a plot fired: if the plug is still the same and has run
  out, its nodes go and the clients are sent the plots (`:decayed`, the caller
  broadcasts); a timer set for a longer wait re-arms itself. Returns
  `{:decayed | :waiting | :stale, state}`.
  """
  @spec decay_due(map(), non_neg_integer(), non_neg_integer()) :: {:decayed | :waiting | :stale, map()}
  def decay_due(%{housing: %{residence: r}} = state, index, plug) do
    case r.plots[index] do
      %{plug_item_id: ^plug} = plot ->
        if decayed?(plot, DateTime.utc_now()) do
          Logger.info("[Housing] the plug #{plug} on plot #{index} of residence #{r.id} ran out of upkeep", residence_id: r.id)
          {:decayed, state |> sync() |> arm(index)}
        else
          {:waiting, arm(state, index)}
        end

      _ ->
        {:stale, state}
    end
  end

  def decay_due(state, _index, _plug), do: {:stale, state}

  @doc "The expiry a plug placed (or repaired) now gets: now plus its upkeep period, nil without upkeep."
  @spec new_expiry(map() | nil, DateTime.t()) :: DateTime.t() | nil
  def new_expiry(nil, _now), do: nil

  def new_expiry(plug, now) do
    case Plugs.upkeep(plug) do
      %{seconds: seconds} -> DateTime.add(now, seconds, :second) |> DateTime.truncate(:second)
      nil -> nil
    end
  end
end
