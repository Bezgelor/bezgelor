defmodule BezgelorWorld.Zone.Harvest do
  @moduledoc """
  Gathering inside a zone instance: HarvestUnit (entity type 5) nodes are
  spawned with the zone's object spawns (`Zone.Creatures`, from NexusForever's
  world database).

  A **gathering node** is such a unit with a Mining, Survivalist, Relic Hunter
  or Farmer row (Creature2.tradeskillHarvestingInfoId, `gathering_node/1`).
  Breaking one by any damage (abilities, the weapon, a gathering tool's spell)
  gathers it (`destroyed/3`): its materials and tradeskill XP, never monster
  loot or kill experience. A node of tier 1 needs no tool (client tips: "Unless you have a
  Laser Pickaxe, you're best off attackin' the nodes for ore"); one of a higher tier needs its
  tradeskill's tool of that tier, as a press does (`BezgelorWorld.Harvest.Tools.hit_check/2`).

  Only a player who may gather the node can damage it (`refusal/2` for a spell's
  hit, `gate/3` for the zone's damage): the node's TradeskillHarvestingInfo
  prerequisite [client `Unit:CanBeHarvestedBy`], e.g. 8038 "Mining tier 1",
  35190 "Mining tier 2 and level 15 or more" (PrerequisiteType 19
  TradeSkillProfession and 1 Level, `BezgelorWorld.Spell.Prerequisite`); farming
  plants have none. Anyone else's hit does nothing and a player is told why
  (`refused/4`). A pet or a creature never damages a node.

  Units of the same type without a gathering tradeskill (the Fallen Trees of "A
  Fiery Escape") are quest objects: they are damaged and die as creatures do,
  but leave no corpse: they go at once and come back on their respawn timer
  (`Zone.Creatures`). The ore of an Osun Ore Deposit falls off while it is hit
  (`Zone.QuestCrystals`).

  A player who presses one (ClientActivateUnit, ClientActivateUnitCast or
  ClientEntityInteract; `used/4`) also gathers it, within reach
  (`BezgelorWorld.Interaction.range/0`), under the same tier and level rules
  and, for a tradeskill that has tools, with a matching tool of the node's tier
  equipped (`press_check/3`, `BezgelorWorld.Harvest.Tools.check/2`). F casts that tool's channel on
  the node (`tool_channel/4`), and the node is gathered when its pulses break it.
  The client builds its "F" prompt from an activate spell that a node's creature lacks, so each node has an invisible companion unit carrying it
  (`Zone.Creatures`, `harvest_companion`); pressing the companion gathers the node
  it stands on, and the companion goes and comes back with it.

  Either way the node disappears for everyone (ServerEntityDestroy) and comes
  back after a designed 3 to 5 minutes, its yield (`BezgelorWorld.Harvest.Yields`)
  drops as loot pinatas for the gatherer (`Zone.Loot.harvested/4`, the F5
  framework; materials go to the supply satchel on pickup), and the gatherer's
  tradeskill gets its tier's XP (`BezgelorWorld.Tradeskills.award_xp/4`).

  A place where the live game had now one plant and now another has one spawn with its `kinds`
  (`tools/spawn_importer/jabbithole_spawns.py`, step 14): one of them stands there, drawn by weight when the
  zone loads and each time the node comes back (`draw_kind/1`).

  Nodes of a residence's harvest plugs (`Zone.HousingPlugs`) follow the same
  rules, with two additions: only the owner, roommates and neighbours may gather
  them, and a neighbour's yield is split with the owner by the residence's
  harvest or garden split.

  The zone calls `used/4` from its activation hooks, `gate/3` and `destroyed/3`
  from its creature damage, and `respawn/2` from the
  `{:harvest_respawn, spawn_def}` timer, which dies with the zone.
  """

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorProtocol.Connection
  alias BezgelorWorld.{Interaction, Tradeskills}
  alias BezgelorWorld.Harvest.{Flask, Tools, Yields}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Tradeskills.Rules
  alias BezgelorWorld.Zone.{ActiveRelicNodes, Creatures, HousingPlugs, Loot, OreWurms, RelicLabs}
  alias Bezgelor.Events

  require Logger

  @harvest_unit 5
  @respawn_ms {180_000, 300_000}
  # Mining, Survivalist, Relic Hunter, Farmer: the tradeskills nodes are gathered with.
  @gathering [13, 15, 18, 20]
  # Designed: a refused player is told again after this long, not at every hit nor for every node an attack reaches.
  @refusal_repeat_ms 5_000
  # Designed: after the database failed to answer, a zone refuses to gather for this long before it asks again.
  @database_retry_ms 10_000
  # When that was: in the zone's process dictionary, as `refusal/2` has no zone state.
  @read_failed_at {__MODULE__, :read_failed_at}
  # A companion unit stands on its node; this far at most is "on" it (metres).
  @companion_reach 3.0

  @doc "The respawn range of a gathered node, in ms (designed)."
  def respawn_range, do: @respawn_ms

  @doc "Does the creature `unit_id` have harvesting data (a node), or is it the invisible companion of one?"
  @spec harvestable?(map(), non_neg_integer()) :: boolean()
  def harvestable?(zone_creatures, unit_id) do
    case Creatures.get(zone_creatures, unit_id, now()) do
      %{spawn_def: %{harvest_companion: id}} when is_integer(id) -> true
      %{entity: %Entity{creature_id: creature_id}} when is_integer(creature_id) -> not is_nil(Data.harvest_node(creature_id))
      _ -> false
    end
  end

  @doc """
  `guid` used unit `unit_id`: a harvest node, or the invisible companion standing on one
  (which gathers that node). Does nothing for any other unit.
  `credit` is called with `(state, guid, unit_id)` before the node goes, to
  give the activation credit (quests, paths) the zone's other paths don't.
  """
  @spec used(map(), non_neg_integer(), non_neg_integer(), (map(), non_neg_integer(), non_neg_integer() -> map())) :: map()
  def used(state, guid, unit_id, credit \\ fn s, _, _ -> s end) do
    case target(state, unit_id) do
      %{spawn_def: spawn_def, entity: %Entity{} = node} -> harvest(state, guid, node, spawn_def, credit)
      nil -> state
    end
  rescue
    error ->
      Logger.error("[Harvest] #{unit_id} by #{guid} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      state
  end

  defp harvest(state, guid, node, spawn_def, credit) do
    info = Data.harvest_node(node.creature_id)

    with %{character: %{id: cid} = character, connection: conn} <- state.player_info[guid] || {:error, :not_here},
         %Entity{position: position, health: h} when is_integer(h) and h > 0 <- state.entities[guid] || {:error, :dead},
         true <- (state.player_info[guid][:ghost] == nil) || {:error, :dead},
         true <- Interaction.distance(position, node.position) <= Interaction.range() || {:error, :out_of_range},
         :ok <- press_check(info, cid, character, quests(state, guid)),
         :ok <- HousingPlugs.permit(state, guid, spawn_def) do
      state = credit.(state, guid, node.guid)
      gather(state, guid, cid, character, conn, node, spawn_def, info)
    else
      {:error, reason} ->
        # (The character is an Ecto struct in the real game: no Access.)
        cid = state.player_info |> Map.get(guid, %{}) |> Map.get(:character) |> then(&(&1 && Map.get(&1, :id)))
        Logger.warning("[Harvest] #{cid || guid} can't gather #{node.creature_id} (#{node.guid}): #{reason}", zone_id: state.zone_id)
        Events.emit(:harvest_refused, %{character_id: cid, creature_id: node.creature_id, reason: reason})
        tell(state, guid, reason, info)
        state

      _ ->
        state
    end
  end

  # The node goes, its yield drops for the gatherer and the tradeskill gets its XP.
  defp gather(state, guid, cid, character, conn, node, spawn_def, info) do
    # What is left of a yield rolled while it was mined (`damaged/4`), read before the node goes.
    mined = get_in(state.zone_creatures.creatures, [node.guid, :mined_drops])
    # Whether it sends up a wurm, if that was decided while it was mined (`damaged/4`).
    wurm_decided = get_in(state.zone_creatures.creatures, [node.guid, :wurm_up])
    zone_creatures = Creatures.remove(state.zone_creatures, node.guid)

    # The invisible unit that gave the node its "F" prompt goes with it, or it stays behind offering a
    # prompt with no node to gather (`respawn/2` brings both back).
    zone_creatures =
      case companion_of(zone_creatures, node) do
        nil -> zone_creatures
        companion_guid -> Creatures.remove(zone_creatures, companion_guid)
      end

    state = HousingPlugs.gathered(%{state | zone_creatures: zone_creatures}, spawn_def)

    # A wurm (`OreWurms`) and an active relic node (`ActiveRelicNodes`) do not come back (the plain
    # node they came from does), and the nodes of a Wurm Tunnel or an Omniplasm Laboratory are there
    # once: the timer takes away the ones left (patch notes 2014-07-31).
    active? = ActiveRelicNodes.active?(spawn_def)

    unless OreWurms.wurm?(spawn_def) or active? or OreWurms.tunnel_world?(state.zone_id) or
             RelicLabs.lab_world?(state.zone_id),
           do: schedule_respawn(spawn_def)

    # A mining node gives its ore or sends up a wurm instead, which gives it when killed (`OreWurms`).
    wurm_up? = wurm_decided == true or (mined == nil and OreWurms.wurm_instead?(state, spawn_def, info))

    # A node on a residence's plot: a neighbour's yield is split with the owner.
    # (An ore or relic node's yield follows its health: `Yields.table/1`.)
    # (Chunks already dropped while it was mined, `damaged/4`, are not dropped again.)
    # (A node that sends up a wurm gives nothing itself: the wurm gives the ore, `OreWurms`.)
    # (An active relic node, also one of a laboratory's, gives more: `ActiveRelicNodes.yield/1`.)
    # (What the Flask of the Harvest adds is rolled here, for the one who gathers the node, also when others mined at
    # it, and is not split with the owner of a plot.)
    yield = fn ->
      if ActiveRelicNodes.active_yield?(spawn_def, info),
        do: ActiveRelicNodes.yield(info),
        else: Yields.roll(info && Map.put(info, :max_health, node.max_health))
    end

    drops =
      cond do
        wurm_up? ->
          []

        mined != nil ->
          HousingPlugs.harvested(state, guid, spawn_def, mined) ++ flask_extra(state, guid, yield)

        true ->
          HousingPlugs.harvested(state, guid, spawn_def, yield.()) ++
            flask_extra(state, guid, yield)
      end

    state = Loot.harvested(state, guid, node, drops)

    # Now and then a gathered relic node wakes up where it stood ("Initiating security protocol!").
    state =
      if ActiveRelicNodes.activate?(spawn_def, info),
        do: ActiveRelicNodes.wake(state, guid, node, spawn_def, info),
        else: state

    {ts, tier} = if info, do: {info.tradeskill_id, info.tier}, else: {nil, nil}
    {xp, packets} = if ts, do: Tradeskills.award_xp(cid, ts, Rules.harvest_xp(ts, tier), :harvest), else: {0, []}
    Enum.each(packets, &send_packet(conn, &1))

    Events.emit(:harvest_gathered, %{
      character_id: cid,
      creature_id: node.creature_id,
      tradeskill_id: ts,
      tier: tier,
      drops: Enum.map(drops, &[&1.item_id, &1.count]),
      xp: xp,
      zone_id: state.zone_id
    })

    :telemetry.execute([:bezgelor, :harvest, :gathered], %{count: 1, xp: xp}, %{tradeskill_id: ts, tier: tier})

    # A killed wurm leaves its tunnel.
    state =
      cond do
        # Only a miner goes into the tunnel: anyone may fight the wurm, and when its digger has left
        # the zone its killer gathers it, who may not mine.
        OreWurms.wurm?(spawn_def) ->
          if may_gather(info, cid, character) == :ok,
            do: OreWurms.wurm_killed(state, guid, node, spawn_def),
            else: state
        wurm_up? -> OreWurms.spawn_wurm(state, guid, node, spawn_def, info)
        true -> state
      end

    Logger.info(
      "[Harvest] #{Map.get(character, :name) || cid} gathered #{node.name || node.creature_id} (#{node.guid}): " <>
        "#{length(drops)} drops, #{xp} XP",
      character_id: cid,
      zone_id: state.zone_id
    )

    state
  end

  # What the player's Flask of the Harvest adds to a node's yield.
  defp flask_extra(state, guid, yield), do: Flask.extra(state.player_info[guid][:auras], yield)

  @doc """
  A gathering node `target_guid` was hit by `attacker_guid`'s damage and lives on, from `health_before`.
  An ore or relic node whose health steps are known (`BezgelorData.NodeHealthSteps`) drops a chunk of its
  ore each time its health falls past a step, as retail did while it was mined (a community tester): its
  yield is rolled at the first such chunk (`Yields.roll/2`, by its health) and kept, and what is left of
  it drops when it breaks (`destroyed/4`). A node on a residence's plot keeps its yield to the end
  (`HousingPlugs` splits it there). Anything else is left alone.
  """
  @spec damaged(map(), non_neg_integer(), non_neg_integer(), number()) :: map()
  def damaged(state, attacker_guid, target_guid, health_before) do
    with {node, spawn_def, info} <- node_at(state, target_guid),
         false <- Map.has_key?(spawn_def, :housing),
         step when is_integer(step) <-
           BezgelorData.NodeHealthSteps.step(node.creature_id) || OreWurms.health_step(node.creature_id),
         # A wurm's chunks go to the miner who dug it up, whoever hits it (`OreWurms.finder/3`).
         attacker_guid = OreWurms.finder(state, attacker_guid, spawn_def),
         %{} <- state.player_info[attacker_guid],
         crossed when crossed > 0 <- steps_lost(node, step, node.health) - steps_lost(node, step, health_before) do
      creature = Map.fetch!(state.zone_creatures.creatures, target_guid)

      # A node gives its chunks or sends up a wurm (`OreWurms`), decided at its first chunk: one that
      # will send up a wurm drops none while it is mined.
      creature =
        if not Map.has_key?(creature, :mined_drops) and OreWurms.wurm_instead?(state, spawn_def, info),
          do: Map.merge(creature, %{mined_drops: [], wurm_up: true}),
          else: creature

      drops = Map.get(creature, :mined_drops) || Yields.roll(Map.put(info, :max_health, node.max_health))

      {now, left} =
        case drops do
          [%{count: n} = primary | rest] when n > 0 ->
            now = min(crossed, n)
            {[%{primary | count: now}], if(n - now > 0, do: [%{primary | count: n - now} | rest], else: rest)}

          _ ->
            {[], drops}
        end

      # (Kept on the node itself, so it goes with it: a respawned node rolls anew.)
      zone_creatures = Creatures.update(state.zone_creatures, target_guid, &Map.put(&1, :mined_drops, left))
      state = %{state | zone_creatures: zone_creatures}
      Loot.harvested(state, attacker_guid, node, now)
    else
      _ -> state
    end
  rescue
    error ->
      Logger.error("[Harvest] #{target_guid} hit by #{attacker_guid} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      state
  end

  # Whole health steps a node of its maximum has lost at `health`.
  defp steps_lost(node, step, health),
    do: BezgelorData.NodeHealthSteps.lost(step, node.max_health, health)

  @doc """
  The harvest data (`BezgelorData.Tradeskills.harvest_node/1`) of a gathering
  node's creature, nil for any other creature (a quest object included).
  """
  @spec gathering_node(non_neg_integer() | nil) :: map() | nil
  def gathering_node(creature_id) when is_integer(creature_id) do
    case Data.harvest_node(creature_id) do
      %{tradeskill_id: ts} = info when ts in @gathering -> info
      _ -> nil
    end
  end

  def gathering_node(_creature_id), do: nil

  @doc """
  Why `attacker` may not damage `victim` (`BezgelorWorld.Spell.Unit` snapshots):
  nil when it may, or `victim` is no gathering node. `:not_a_gatherer` (a pet, a
  creature), `:tradeskill` (not learned), `:tradeskill_tier`, `:level`, for a node above tier 1
  `:no_tool` (none for its tradeskill is equipped) or `:tool_tier` (the equipped one is too weak), or
  `:unavailable` (the database did not answer).
  """
  @spec refusal(map(), map()) ::
          nil
          | :not_a_gatherer
          | :tradeskill
          | :tradeskill_tier
          | :level
          | :no_tool
          | :tool_tier
          | :unavailable
  def refusal(%{entity_type: @harvest_unit, creature_id: creature_id}, attacker) do
    with false <- creature_id in OreWurms.wurm_creatures(),
         %{} = info <- gathering_node(creature_id),
         %{type: :player, character_id: cid} <- attacker,
         :ok <- may_gather(info, cid, attacker),
         :ok <- hit_tool_check(cid, info) do
      nil
    else
      # An ore wurm is fought by anyone (a community tester, 2026-12-15); its tunnel stays a
      # miner's (`gather/8`).
      true -> nil
      nil -> nil
      {:error, reason} -> reason
      _ -> :not_a_gatherer
    end
  end

  def refusal(_victim, _attacker), do: nil

  @doc """
  May `attacker_guid` damage unit `target_guid` in this zone? `:ok` for anything
  but a gathering node, else `:ok` or `{:error, reason}` (`refusal/2`, or why a
  residence's plot refuses the player).
  """
  @spec gate(map(), non_neg_integer(), non_neg_integer()) :: :ok | {:error, atom()}
  def gate(state, target_guid, attacker_guid) do
    case node_at(state, target_guid) do
      # An ore wurm is fought by anyone (`refusal/2`).
      {_node, %{ore_wurm: _}, _info} ->
        :ok

      {_node, spawn_def, info} ->
        with true <- EntityId.player?(attacker_guid),
             %{character: %{id: cid} = character} <- state.player_info[attacker_guid],
             :ok <-
               may_gather(info, cid, %{level: level(state.entities[attacker_guid], character)}),
             :ok <- hit_tool_check(cid, info) do
          HousingPlugs.permit(state, attacker_guid, spawn_def)
        else
          {:error, reason} -> {:error, reason}
          _ -> {:error, :not_a_gatherer}
        end

      nil ->
        :ok
    end
  end

  @doc "Is unit `guid` of this zone a gathering node (`gathering_node/1`)?"
  @spec node?(map(), non_neg_integer()) :: boolean()
  def node?(state, guid), do: node_at(state, guid) != nil

  defp node_at(state, guid) do
    with %{spawn_def: %{entity_type: @harvest_unit} = spawn_def, entity: %Entity{} = node} <-
           Map.get(state.zone_creatures.creatures, guid),
         %{} = info <- gathering_node(node.creature_id) do
      {node, spawn_def, info}
    else
      _ -> nil
    end
  end

  defp level(%Entity{level: level}, _character) when is_integer(level), do: level
  defp level(_entity, character), do: Map.get(character, :level) || 1

  # Who may gather a node at all: its tradeskill, tier and level (`can_harvest?/3`), with the reason when not.
  # This gates every way of gathering, a hit as much as a press. A quest object of this unit type has no
  # tradeskill, but may have a condition that reads the player's quests (`quests`).
  defp may_gather(info, cid, character, quests \\ nil) do
    with {:ok, tiers} <- stored(cid, fn -> Tradeskills.tiers(cid) end) do
      cond do
        can_harvest?(info, character, tiers, quests) -> :ok
        info.tradeskill_id == nil -> {:error, :quest_object}
        not Map.has_key?(tiers, info.tradeskill_id) -> {:error, :tradeskill}
        tiers[info.tradeskill_id] < (info.tier || 1) -> {:error, :tradeskill_tier}
        true -> {:error, :level}
      end
    end
  end

  @doc """
  What the database holds of character `cid`, read by `read` in the zone's own process: `{:ok, result}` or
  `{:error, :unavailable}`. A database that is away or has no free connection raises there, and an error nothing
  catches ends the zone and disconnects everyone in it: who may gather is not known then, so nobody does, and the
  player is told to try again. The whole zone waits for such a read (4 to 6 s), and every hit on a node makes one, so
  after a read that failed none is made for `@database_retry_ms`.
  """
  @spec stored(integer(), (-> result)) :: {:ok, result} | {:error, :unavailable} when result: var
  def stored(cid, read) do
    failed_at = Process.get(@read_failed_at)

    if is_integer(failed_at) and now() - failed_at < database_retry_ms(),
      do: {:error, :unavailable},
      else: read_stored(cid, read)
  end

  defp read_stored(cid, read) do
    {:ok, read.()}
  rescue
    error ->
      Logger.error("[Harvest] #{cid}'s skills or tool not read: #{Exception.message(error)}")
      Process.put(@read_failed_at, now())
      {:error, :unavailable}
  end

  defp database_retry_ms,
    do: Application.get_env(:bezgelor_world, :harvest_database_retry_ms, @database_retry_ms)

  # A press (F) also needs the node's tool (`tool_check/2`); a hit needs one only above tier 1 (`hit_tool_check/2`).
  defp press_check(info, cid, character, quests) do
    with :ok <- may_gather(info, cid, character, quests), do: tool_check(cid, info)
  end

  defp quests(state, guid), do: state.player_info |> Map.get(guid, %{}) |> Map.get(:quests)

  # The tool in the Tool slot must be one for the node's tradeskill, of its tier
  # (BezgelorWorld.Harvest.Tools).
  defp tool_check(_cid, nil), do: :ok

  defp tool_check(cid, info) do
    with {:ok, tool} <- worn_tool(cid, info), do: Tools.check(info, tool)
  end

  # (the cache of what is worn asks the database when it does not hold it)
  defp worn_tool(cid, info), do: stored(cid, fn -> Tools.worn_tool(cid, info.tradeskill_id) end)

  # (A node of tier 1 asks for no tool.)
  defp hit_tool_check(cid, info) do
    if Tools.tiered?(info) do
      with {:ok, tool} <- worn_tool(cid, info), do: Tools.hit_check(info, tool)
    else
      :ok
    end
  end

  @doc """
  May `guid` gather `node` right now, by a press: the checks `used/4` makes before it
  rewards, without the rewards, so the gathering cast starts only when the press will
  succeed. `{:ok, info}` or `{:error, reason}`.
  """
  @spec can_gather(map(), non_neg_integer(), Entity.t(), map()) :: {:ok, map() | nil} | {:error, atom()}
  def can_gather(state, guid, %Entity{} = node, spawn_def) do
    info = Data.harvest_node(node.creature_id)

    with %{character: %{id: cid} = character} <- state.player_info[guid] || {:error, :not_here},
         %Entity{position: position, health: h} when is_integer(h) and h > 0 <- state.entities[guid] || {:error, :dead},
         true <- state.player_info[guid][:ghost] == nil || {:error, :dead},
         true <- Interaction.distance(position, node.position) <= Interaction.range() || {:error, :out_of_range},
         :ok <- press_check(info, cid, character, quests(state, guid)),
         :ok <- HousingPlugs.permit(state, guid, spawn_def) do
      {:ok, info}
    else
      {:error, _} = error -> error
      _ -> {:error, :not_here}
    end
  end

  @doc """
  A press on `node` was refused for `reason` before its gathering cast: say so as a press
  that is refused at once does (log, event and, when the reason is the player's to fix, a line of chat).
  """
  @spec press_refused(map(), non_neg_integer(), Entity.t(), atom()) :: map()
  def press_refused(state, guid, %Entity{} = node, reason) do
    cid = state.player_info |> Map.get(guid, %{}) |> Map.get(:character) |> then(&(&1 && Map.get(&1, :id)))
    Logger.warning("[Harvest] #{cid || guid} can't gather #{node.creature_id} (#{node.guid}): #{reason}", zone_id: state.zone_id)
    Events.emit(:harvest_refused, %{character_id: cid, creature_id: node.creature_id, reason: reason})
    tell(state, guid, reason, Data.harvest_node(node.creature_id))
    state
  end

  @doc """
  The node a press on unit `unit_id` names (`%{spawn_def, entity}`): the node itself, or the node the
  invisible companion `unit_id` stands on. Nil for any other unit.
  """
  @spec target(map(), non_neg_integer()) :: map() | nil
  def target(state, unit_id) do
    case Creatures.get(state.zone_creatures, unit_id, now()) do
      %{spawn_def: %{harvest_companion: id}, entity: %Entity{position: pos}} when is_integer(id) ->
        state.zone_creatures.creatures
        |> Map.values()
        |> Enum.find(fn cs ->
          cs.spawn_def[:entity_type] == @harvest_unit and cs.entity.creature_id == id and
            Interaction.distance(cs.entity.position, pos) < @companion_reach
        end)

      %{spawn_def: spawn_def, entity: %Entity{creature_id: creature_id}} = cs ->
        if spawn_def[:entity_type] == @harvest_unit or (is_integer(creature_id) and Data.harvest_node(creature_id)),
          do: cs

      _ ->
        nil
    end
  end

  # The invisible unit standing on `node` (`Zone.Creatures`, harvest_companion), or nil.
  defp companion_of(zone_creatures, %Entity{} = node) do
    Enum.find_value(zone_creatures.creatures, fn {guid, cs} ->
      with %{harvest_companion: id} when id == node.creature_id <- cs.spawn_def,
           true <- Interaction.distance(cs.entity.position, node.position) < @companion_reach do
        guid
      else
        _ -> nil
      end
    end)
  end

  @doc """
  A player's hit on node `target_guid` was refused for `reason`: tell it why,
  once in a while whatever the node (an attack may reach several).
  """
  @spec refused(map(), non_neg_integer(), non_neg_integer(), atom()) :: map()
  def refused(state, attacker_guid, target_guid, reason) do
    time = now()

    with %{} = player <- state.player_info[attacker_guid],
         {node, _spawn_def, info} <- node_at(state, target_guid),
         false <- told?(Map.get(player, :harvest_told), time) do
      cid = Map.get(player.character, :id)
      Logger.info("[Harvest] #{cid}'s hit on node #{node.creature_id} (#{target_guid}) refused: #{reason}", zone_id: state.zone_id)
      Events.emit(:harvest_refused, %{character_id: cid, creature_id: node.creature_id, reason: reason})
      tell(state, attacker_guid, reason, info)
      put_in(state.player_info[attacker_guid], Map.put(player, :harvest_told, time))
    else
      _ -> state
    end
  end

  defp told?(nil, _time), do: false
  # As `{guid, time}` in a zone that was running before this was loaded into it.
  defp told?({_guid, at}, time), do: told?(at, time)
  defp told?(at, time), do: time - at < @refusal_repeat_ms

  @doc """
  Unit `target_guid` was killed by `killer_guid`'s damage: a gathering node is
  gathered by the killer (the node goes at once and comes back like a pressed
  one), after `credit` (as for `used/4`). Anything else is left to its corpse.
  """
  @spec destroyed(map(), non_neg_integer(), non_neg_integer(), (map(), non_neg_integer(), non_neg_integer() -> map())) ::
          map()
  def destroyed(state, killer_guid, target_guid, credit \\ fn s, _, _ -> s end) do
    with {node, spawn_def, info} <- node_at(state, target_guid),
         # A wurm is the find of the miner who dug it up: its ore and tunnel are theirs, whoever
         # landed the last hit (`OreWurms.finder/3`).
         killer_guid = OreWurms.finder(state, killer_guid, spawn_def),
         %{character: %{id: cid} = character, connection: conn} <- state.player_info[killer_guid] do
      # The ore is the goal, not the means: a broken node is credited like a pressed one (quests, paths,
      # activities), once, before the node goes.
      state = credit.(state, killer_guid, node.guid)
      gather(state, killer_guid, cid, character, conn, node, spawn_def, info)
    else
      _ -> state
    end
  rescue
    error ->
      Logger.error("[Harvest] #{target_guid} broken by #{killer_guid} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      state
  end

  # Tell the player why a node refused them when the reason is theirs to fix, or will pass.
  defp tell(state, guid, :unavailable, _info) do
    text = "You cannot gather this right now. Try again in a moment."

    with %{connection: conn} <- state.player_info[guid] do
      send_packet(conn, BezgelorProtocol.Packets.World.Chat.ServerChat.system(text))
    end
  end

  defp tell(state, guid, reason, %{} = info)
       when reason in [:tradeskill, :tradeskill_tier, :level, :no_tool, :tool_tier] do
    skill = tradeskill_name(info.tradeskill_id)

    text =
      case reason do
        :tradeskill -> "You need the #{skill} tradeskill to gather this."
        :tradeskill_tier -> "You need #{skill} tier #{info.tier} to gather this."
        :level -> "Your level is too low to gather this."
        :no_tool -> "You need a #{tool_name(info)} equipped in your tool slot to gather this."
        :tool_tier -> "Your #{tool_name(info)} is too weak for this node (tier #{info.tier})."
      end

    with %{connection: conn} <- state.player_info[guid] do
      send_packet(conn, BezgelorProtocol.Packets.World.Chat.ServerChat.system(text))
    end
  end

  defp tell(_state, _guid, _reason, _info), do: :ok

  defp tradeskill_name(13), do: "Mining"
  defp tradeskill_name(15), do: "Survivalist"
  defp tradeskill_name(18), do: "Relic Hunter"
  defp tradeskill_name(20), do: "Farming"

  defp tool_name(%{tradeskill_id: 13}), do: "Laser Pickaxe"
  defp tool_name(%{tradeskill_id: 15}), do: "Laser Chainsaw"
  defp tool_name(%{tradeskill_id: 18}), do: "Relic Blaster"
  defp tool_name(_), do: "gathering tool"

  @doc """
  The channel (Spell4) a press of F by `guid` casts on a node (its `spawn_def` and `info`): that of the tool the
  player wears (`Tools.gathering_spell/2`). Nil where no tool gathers it (farming, a quest object) and for an ore
  wurm, whose faction the channels do not hit.
  """
  @spec tool_channel(map(), non_neg_integer(), map(), map() | nil) :: pos_integer() | nil
  def tool_channel(state, guid, spawn_def, %{tradeskill_id: tradeskill_id}) do
    with true <- Tools.needs_tool?(tradeskill_id) and not OreWurms.wurm?(spawn_def),
         %{character: %{id: cid}} <- state.player_info[guid] do
      cid |> Tools.worn_tool(tradeskill_id) |> Tools.gathering_spell(tradeskill_id)
    else
      _ -> nil
    end
  end

  def tool_channel(_state, _guid, _spawn_def, _info), do: nil

  # The harvesting spell of a node's tradeskill (Spell4, all a 2 s cast and a
  # 5 m range), for a press that casts no tool's channel (`tool_channel/4`): the node
  # is harvested when it completes. "Generic Quest Spell - Rocks Harvesting" 451
  # and its siblings, one per resource.
  @harvest_spells %{13 => 451, 15 => 453, 18 => 455}

  @doc "The harvesting spell (Spell4) of a tradeskill, or nil."
  @spec harvest_spell(non_neg_integer() | nil) :: non_neg_integer() | nil
  def harvest_spell(tradeskill_id), do: Map.get(@harvest_spells, tradeskill_id)

  @doc """
  Can a character (`%{level}`) with these tradeskill tiers gather a node
  (`BezgelorData.Tradeskills.harvest_node/1`, nil for a node without harvesting
  info)? Pure. `quests` is the player's quest log: the Osun Ore Deposits of Exanite Examination (6733)
  ask for that quest's step (Prerequisite 10971) and no tradeskill.
  """
  @spec can_harvest?(map() | nil, map(), %{non_neg_integer() => non_neg_integer()}, map() | nil) :: boolean()
  def can_harvest?(node, character, tiers, quests \\ nil)
  def can_harvest?(nil, _character, _tiers, _quests), do: true
  def can_harvest?(%{prerequisite_id: 0}, _character, _tiers, _quests), do: true

  def can_harvest?(%{prerequisite_id: id}, character, tiers, quests) do
    unit = %{level: Map.get(character, :level, 1), tradeskills: tiers}
    Prerequisite.met?(id, if(quests, do: Map.put(unit, :quests, quests), else: unit))
  end

  @doc "A gathered node comes back (the `{:harvest_respawn, spawn_def}` timer)."
  @spec respawn(map(), map()) :: map()
  def respawn(state, %{housing: _} = spawn_def), do: HousingPlugs.respawn(state, spawn_def)

  def respawn(state, spawn_def) do
    spawn_def = draw_kind(spawn_def)
    {_, zone_creatures} = Creatures.spawn_dynamic(state.zone_creatures, spawn_def)
    %{state | zone_creatures: Creatures.spawn_harvest_companion(zone_creatures, spawn_def)}
  end

  @doc """
  The spawn of a place with several `kinds` (`%{creature_id, display_info, weight}`) as one of them, by weight; any other
  spawn as it is.
  """
  @spec draw_kind(map()) :: map()
  def draw_kind(%{kinds: [_ | _] = kinds} = spawn_def) do
    roll = kinds |> Enum.sum_by(& &1.weight) |> :rand.uniform()

    kind =
      Enum.reduce_while(kinds, roll, fn kind, left ->
        if left <= kind.weight, do: {:halt, kind}, else: {:cont, left - kind.weight}
      end)

    Map.merge(spawn_def, Map.take(kind, [:creature_id, :display_info]))
  end

  def draw_kind(spawn_def), do: spawn_def

  defp schedule_respawn(spawn_def) do
    {low, high} = @respawn_ms
    Process.send_after(self(), {:harvest_respawn, spawn_def}, Enum.random(low..high))
  end

  defp send_packet(conn, %module{} = packet) do
    {:ok, writer} = module.write(packet, BezgelorProtocol.PacketWriter.new())
    Connection.send_packet(conn, module.opcode(), BezgelorProtocol.PacketWriter.to_binary(writer))
  end

  defp now, do: System.monotonic_time(:millisecond)
end
