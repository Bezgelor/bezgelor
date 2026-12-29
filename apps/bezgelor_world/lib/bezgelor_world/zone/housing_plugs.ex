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
  Machine's vendor, the Storage Unit's bank, the Training Grounds' dummy, the Far-Trader,
  the Datascape portal, which is walked into (`Zone.PortalPads`), the Biome plugs'
  portals and the doors of the rooms under a plot (`HousingRooms`).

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

  alias BezgelorWorld.Zone.{
    Creatures,
    HousingRooms,
    Lifts,
    Platforms,
    PortalPads,
    ScriptHooks,
    VisibilityGates
  }

  require Logger

  # BuildState of a finished plug (4; see Housing.Rules).
  @build_complete BezgelorWorld.Housing.Rules.build_complete()
  # Process.send_after takes at most 2^32 ms (49 days); longer waits re-check daily.
  @max_wait_ms 86_400_000

  # -- sync -----------------------------------------------------------------------------

  @doc "The zone loaded its residence: spawn the nodes, arm the decay timers."
  @spec loaded(map()) :: map()
  def loaded(%{housing: %{residence: _}} = state), do: state |> start_upkeep() |> sync() |> arm_all()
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
  Plot `index` had the plug `old` and may have another now: what was sown on it goes with a garden that is
  gone. A garden that takes another garden's place (a higher tier) keeps the plants: every tier has the same ground.
  What a plug's script keeps of the plot (`keep/3`, as the pumera den's meals) is not sown, and stays.
  """
  @spec replanted(map(), non_neg_integer(), non_neg_integer()) :: map()
  def replanted(%{housing: %{residence: r}} = state, index, old) do
    plug = r.plots[index].plug_item_id
    {sown, kept} = Map.split_with(r.garden || %{}, fn {key, _} -> sown_on?(key, index) end)

    if sown == %{} or plug == old or (garden?(plug) and garden?(old)),
      do: state,
      else: save_garden(state, kept)
  end

  defp garden?(plug), do: match?({:garden, _tier}, Plugs.harvest(plug))

  # A sowing's key is "plot:slot" (`garden_key/1`), what a script keeps is "plot:name".
  defp sown_on?(key, index), do: Regex.match?(~r/\A#{index}:\d+\z/, key)

  @doc """
  Bring the zone's nodes in line with the plots: nodes of plugs that are gone,
  decayed or changed are removed; a harvest plug with no nodes yet gets them, a
  garden with what is sown on it.
  """
  @spec sync(map()) :: map()
  def sync(%{housing: %{residence: r}} = state) do
    now = DateTime.utc_now()
    wanted = wanted(r, now)
    have = Map.get(state.housing, :nodes, %{})

    removed = removed(have, wanted)
    kept = Map.drop(have, removed)
    added = for {index, plug} <- wanted, not Map.has_key?(kept, index), do: {index, plug}

    for index <- removed,
        {plug, _gen} = have[index],
        do: HousingRooms.put_out(state, r, index, plug)

    state = Enum.reduce(removed, state, &despawn(&2, &1))

    {state, spawned} =
      Enum.reduce(added, {state, %{}}, fn {index, plug}, {st, acc} ->
        # A generation per spawn: a respawn timer of an earlier plug on this plot finds another one.
        gen = System.unique_integer([:positive])
        {spawn_nodes(st, r, index, plug, gen), Map.put(acc, index, {plug, gen})}
      end)

    state = put_in(state.housing[:nodes], Map.merge(kept, spawned))
    state = if spawned == %{}, do: state, else: restore_garden(state, Map.keys(spawned))
    # (The Rocket Platform's elevator, the Ferris Wheel's cars.)
    state =
      if removed == [] and added == [],
        do: state,
        else: state |> Lifts.refresh() |> Platforms.refresh(System.monotonic_time(:millisecond)) |> refresh_gates() |> refresh_pads()

    sync_challenge_plots(state)
  end

  def sync(state), do: state

  defp removed(have, wanted),
    do: for({index, {plug, _gen}} <- have, Map.get(wanted, index) != plug, do: index)

  @doc """
  The players (guids) in the room of a plug that `sync/1` takes away once the residence is `r`. They are put out
  then, and must not be sent the change of the plot before: the room would go from under them.
  """
  @spec losing_room(map(), map()) :: [non_neg_integer()]
  def losing_room(state, r) do
    have = Map.get(state.housing, :nodes, %{})

    for index <- removed(have, wanted(r, DateTime.utc_now())),
        {plug, _gen} = have[index],
        guid <- HousingRooms.inside(state, r, index, plug),
        do: guid
  end

  # The units only some steps of a quest show (the Corrupted Laboratory's) or one faction sees (a Biome plug's
  # portals): the zone indexed its creatures before the plug's came. Its own message then takes them from the view
  # of the players here, or gives them back.
  # A placed decor's unit has no such rule here (the Shade's Eve candy bowls'): it is seen with its decor.
  defp refresh_gates(%{zone_creatures: %{creatures: creatures}} = state) do
    ruled = Map.reject(creatures, fn {_, c} -> match?(%{spawn_def: %{housing: %{decor: _}}}, c) end)
    gates = VisibilityGates.index(%{creatures: ruled})
    checklist = VisibilityGates.checklist_index(%{creatures: ruled})
    old_limits = Map.get(state, :faction_limited, %{})
    # (The renown vendors' are not in their creatures' rows: `Zone.HousingVendor` keeps them.)
    limits =
      old_limits
      |> Map.take(Map.keys(creatures))
      |> Map.merge(VisibilityGates.faction_limited(%{creatures: ruled}))

    if gates != Map.get(state, :visibility_gates, %{}) or
         checklist != Map.get(state, :checklist_gates, %{}) or
         limits != old_limits,
       do: send(self(), :housing_plug_gates)

    Map.merge(state, %{
      visibility_gates: gates,
      checklist_gates: checklist,
      faction_limited: limits
    })
  end

  # The portals that are walked into (the Datascape Raid Portal's): the zone indexed its own before the plug's came.
  defp refresh_pads(state), do: Map.put(state, :portal_pads, PortalPads.index(state.zone_creatures))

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
    # The plot's world socket: the client knows a prop of the plug's cell by it too, and it tells the client which
    # residence a unit belongs to (the Eldan Statue is offered to the residence's owner and neighbours only).
    units = Enum.map(units, &Map.put(&1, :socket_id, socket_id))
    for spawn_def <- nodes ++ units, do: put_in(spawn_def.housing[:gen], gen)
  end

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
  def respawn(state, %{housing: %{kind: :plant, ground: ground}}), do: respawn(state, ground)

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

  @doc "A garden's plant was gathered: nothing is sown there any more (`respawn/2` brings its ground back)."
  @spec gathered(map(), map()) :: map()
  def gathered(%{housing: %{residence: r}} = state, %{housing: %{kind: :plant} = h}) do
    key = garden_key(h)
    state = save_garden(state, Map.delete(r.garden || %{}, key))
    put_in(state.housing[:planted], Map.delete(Map.get(state.housing, :planted, %{}), key))
  end

  def gathered(state, _spawn_def), do: state

  @doc "A sown plant's next stage is due."
  @spec grown(map(), String.t()) :: map()
  def grown(state, key) do
    case get_in(state, [:housing, :planted, key]) do
      guid when is_integer(guid) -> show_plant(state, key, guid)
      _ -> state
    end
  end

  # The ground of the plots `indexes` was laid (the residence loaded, a garden was built): what is sown on it shows.
  defp restore_garden(%{housing: %{residence: %{garden: %{} = garden}}} = state, indexes) when map_size(garden) > 0 do
    for(%{spawn_def: %{housing: %{kind: :garden, plot: plot} = h}, entity: %{guid: guid}} <- Creatures.list(state.zone_creatures),
        plot in indexes and Map.has_key?(garden, garden_key(h)),
        do: {garden_key(h), guid})
    |> Enum.reduce(state, fn {key, guid}, st -> show_plant(st, key, guid) end)
  end

  defp restore_garden(state, _indexes), do: state

  @doc """
  The residence keeps `value` under `key` for a plug's script (`{:residence_keeps, key, value}`), or no longer (nil). It is
  stored with the sown ground, whose keys are "plot:slot": a script's key is "plot:name".
  """
  @spec keep(map(), String.t(), term()) :: map()
  def keep(%{housing: %{residence: %{} = r}} = state, key, value) do
    garden = r.garden || %{}

    case Map.get(garden, key) do
      ^value -> state
      _ when is_nil(value) -> save_garden(state, Map.delete(garden, key))
      _ -> save_garden(state, Map.put(garden, key, value))
    end
  end

  def keep(state, _key, _value), do: state

  defp garden_key(%{plot: plot, slot: slot}), do: "#{plot}:#{slot}"

  # The zone goes on with the new garden when it cannot be stored: the next change writes the whole of it.
  defp save_garden(%{housing: %{residence: r}} = state, garden) do
    case store_garden(r.id, garden) do
      {:ok, _} -> :ok
      {:error, reason} -> Logger.warning("[Housing] the garden of residence #{r.id} was not saved: #{inspect(reason, limit: 5)}")
    end

    put_in(state.housing.residence, Residence.update(r, %{garden: garden}))
  end

  defp store_garden(residence_id, garden) do
    BezgelorDb.Housing.update(residence_id, %{garden: garden})
  rescue
    error -> {:error, Exception.message(error)}
  catch
    :exit, reason -> {:error, reason}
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
      # One timer a plant: it is shown again when its garden is built anew, with the last one still running.
      timers = Map.get(state.housing, :growing, %{})
      if timers[key], do: Process.cancel_timer(timers[key])

      timers =
        if stage < 2,
          do: Map.put(timers, key, Process.send_after(self(), {:housing_plant_grown, key}, max(next, 1_000))),
          else: Map.delete(timers, key)

      planted = Map.get(state.housing, :planted, %{})
      planted = if match?({:ok, _}, result), do: Map.put(planted, key, elem(result, 1)), else: Map.delete(planted, key)
      %{state | zone_creatures: cs, housing: Map.merge(state.housing, %{planted: planted, growing: timers})}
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

  @doc "The plots `position` stands on whose plug has challenge `id` (two plugs of one kind have the same)."
  @spec plots_at(map(), {number(), number(), number()} | nil, pos_integer()) :: [
          non_neg_integer()
        ]
  def plots_at(state, {_, _, _} = position, id) do
    for {index, %{area: area, challenges: ids}} <- challenge_plots(state),
        id in ids,
        PlugChallenges.inside?(area, position),
        do: index
  end

  def plots_at(_state, _position, _id), do: []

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
        Enum.reduce(guids, st, &ScriptHooks.despawn_brood(&2, &1, effect))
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

  @doc """
  Player `guid` began plug challenge `id` without the unit whose use starts it: with the client's Start or Retry
  button, or by a group member's share. The units of the plot the player stands on, one of each kind, are signalled
  `:challenge_started` (`%{player: guid, challenge: id}`), and that unit's script brings the minigame as its use would.
  """
  @spec challenge_started(map(), non_neg_integer(), pos_integer(), function()) :: map()
  def challenge_started(state, guid, id, effect) do
    with %{position: {_, _, _} = at} <- state.entities[guid],
         {index, _plot} <-
           Enum.find(challenge_plots(state), fn {_index, %{area: area, challenges: ids}} ->
             id in ids and PlugChallenges.inside?(area, at)
           end),
         {_key, guids} <- get_in(state, [:housing, :challenge_units, index]) do
      units = for unit <- guids, %{entity: %{creature_id: kind}} <- [state.zone_creatures.creatures[unit]], do: {kind, unit}

      units
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.reduce(state, fn {_kind, unit}, st ->
        ScriptHooks.signal_unit(st, unit, :challenge_started, %{player: guid, challenge: id}, effect)
      end)
    else
      _ -> state
    end
  end

  # -- who may harvest, and the split ---------------------------------------------------

  @doc """
  May player `guid` harvest a node of this residence? `:ok` for the owner,
  roommates and neighbours; `{:error, :not_neighbour}` for a visitor and
  `{:error, :owner_only}` for a neighbour at a garden set to owner only.
  """
  @spec permit(map(), non_neg_integer(), map()) :: :ok | {:error, atom()}
  def permit(%{housing: %{residence: r}} = state, guid, %{housing: %{kind: kind}}) do
    case state.player_info[guid] do
      %{character: character} ->
        case Residence.relation(r, character) do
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
  broadcasts), once; a timer set for a longer wait re-arms itself. Returns
  `{:decayed | :waiting | :stale, state}`.
  """
  @spec decay_due(map(), non_neg_integer(), non_neg_integer()) :: {:decayed | :waiting | :stale, map()}
  def decay_due(%{housing: %{residence: r}} = state, index, plug) do
    case r.plots[index] do
      %{plug_item_id: ^plug} = plot ->
        if decayed?(plot, DateTime.utc_now()) do
          Logger.info("[Housing] the plug #{plug} on plot #{index} of residence #{r.id} ran out of upkeep", residence_id: r.id)
          # (No timer until it is repaired or replaced: armed again, it would fire at once, over and over.)
          {:decayed, sync(state)}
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
