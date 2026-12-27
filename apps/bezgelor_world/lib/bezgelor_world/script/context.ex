defmodule BezgelorWorld.Script.Context do
  @moduledoc """
  What a script hook sees: its own `state`, its `owner` (the creature's unit id
  for creature scripts, the quest or event id for quest and public-event
  scripts, nil for map and player scripts), its registry `args`, the time
  (`now`, monotonic ms) and read-only queries on the zone it runs in.

  The queries read the zone instance's state directly (scripts run inside the
  zone process, so this costs nothing and is always consistent with what the
  zone does next). Scripts must not reach into the zone state themselves; the
  functions here are the stable surface:

    * `owner/1` - the owner creature as an entity view (see `creature/2`)
    * `players/1`, `player/2`, `players_in_range/3`, `random_player/2`
    * `creature/2`, `creatures/2` (the living of a Creature2 id), `bodies/2` (its dead), `creatures_in_range/3`
    * `route_event_in/3` - when a creature next passes a marked node of its spline
    * `quest_state/3` - a player's QuestState for a quest (nil if not in its log)
    * `quest_log/2` - a player's quest log (`BezgelorWorld.Quest.QuestLog`), nil if none
    * `challenge/3` - a player's running challenge (`%{count, tier, ends_at}`), nil if it does not run
    * `spawn_data/1` - the `script_data` the owner was spawned with
    * `spawned/2` - unit ids this script spawned with a tag
    * `threat/1` - the owner's threat list, highest first (`threat/2`: any creature's)
    * `kept/2`, `residence_relation/2`, `residence_owner?/2` - what a residence keeps for a script, and what a player is there
    * `in_fight/1` - the players who have a share of the owner's kill
    * `zone/1` - `{world_id, instance_id}`
    * `instance/1` - for an instanced map (F4, `BezgelorWorld.Instances`): its
      `kind`, `owner` (`{:group, id}` or `{:solo, character_id}`),
      `difficulty`, `prime_level`, `defeated` encounters; nil in the open world.
      A map script binds to a world id and runs once per instance of it, with
      its own state.

  Entity views are maps: `guid`, `type` (:player | :creature), `creature_id`,
  `name`, `position`, `level`, `faction`, `health`, `max_health`,
  `health_pct`, `alive?`, and for creatures `in_combat?`, `target`.
  """

  alias BezgelorCore.{AI, Entity, Spline}
  alias BezgelorData.Instances
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, DuelHooks, Duels}

  # InventoryLocation 1
  @bags 1

  defstruct [:zone, :world_id, :key, :owner, :state, :args, :now, :z, spawned: %{}]

  @type t :: %__MODULE__{}

  @doc false
  def new(zone_state, key, owner, state, args, spawned, now) do
    %__MODULE__{
      zone: {zone_state.zone_id, zone_state.instance_id},
      world_id: zone_state.zone_id,
      key: key,
      owner: owner,
      state: state,
      args: args,
      spawned: spawned || %{},
      now: now,
      z: zone_state
    }
  end

  @doc "The script's own state."
  def state(%__MODULE__{state: state}), do: state

  @doc "The script's registry arguments (an encounter spec, ...)."
  def args(%__MODULE__{args: args}), do: args

  @doc "Monotonic milliseconds."
  def now(%__MODULE__{now: now}), do: now

  @doc "`{world_id, instance_id}`."
  def zone(%__MODULE__{zone: zone}), do: zone

  @doc "The instanced map this zone instance is (kind, owner, difficulty, ...), or nil."
  def instance(%__MODULE__{z: z}), do: get_in(z, [:zone_data, :instance])

  @doc "The owner creature's entity view (nil when not a creature script or gone)."
  def owner(%__MODULE__{owner: guid} = ctx) when is_integer(guid), do: creature(ctx, guid)
  def owner(_ctx), do: nil

  @doc "Does a script run under `key` in this zone (one loaded on demand, `{:start_script, key, ...}`)?"
  def running?(%__MODULE__{z: z}, key), do: BezgelorWorld.Zone.ScriptHooks.running?(z, key)

  @doc "The state of the script that runs under `key` in this zone, or nil (`running?/2`)."
  def run_state(%__MODULE__{z: z}, key), do: BezgelorWorld.Zone.ScriptHooks.run_state(z, key)

  # -- players ---------------------------------------------------------------------

  @doc "Is `unit_id` a unit the player's client is not sent: used up, hidden by a script or by its own visibility gate?"
  def unseen?(%__MODULE__{z: z}, player_guid, unit_id),
    do: BezgelorWorld.Zone.Instance.unseen?(z.player_info[player_guid] || %{}, unit_id)

  @doc "Is the player still in this script's range since its last on_enter_range, on the same visit?"
  def in_range?(%__MODULE__{z: z, key: key}, guid),
    do: MapSet.member?(z.scripts.instances[key].in_range, guid)

  @doc "Every player in the zone."
  def players(%__MODULE__{z: z}) do
    for {guid, info} <- z.player_info, %Entity{} = e <- [z.entities[guid]], do: player_view(e, info)
  end

  @doc "One player, or nil."
  def player(%__MODULE__{z: z}, guid) do
    with %{} = info <- z.player_info[guid], %Entity{} = e <- z.entities[guid], do: player_view(e, info)
  end

  @doc """
Whether a script took `unit_id` out of the player's view (`{:hide_from, ...}`). A script whose
unit the player already used (a taken flag) checks this before acting on the player again.
"""
  def hidden_from?(%__MODULE__{z: z}, player_guid, unit_id) do
    case z.player_info[player_guid] do
      %{script_hidden: %MapSet{} = hidden} -> MapSet.member?(hidden, unit_id)
      _ -> false
    end
  end

  @doc "Does player `guid` have a companion of Creature2 `creature_id` (`{:companion, ...}`)?"
  def companion?(%__MODULE__{z: z}, guid, creature_id),
    do: BezgelorWorld.Zone.Pets.companion?(z.player_info[guid], creature_id)

  @doc "Is player `guid` in combat?"
  def in_combat?(%__MODULE__{z: z}, guid), do: MapSet.member?(z.players_in_combat, guid)

  @doc "The duels being fought in the zone (past their countdown): each its id and its two players."
  @spec duels(t()) :: [%{id: pos_integer(), players: [non_neg_integer()]}]
  def duels(%__MODULE__{z: z}) do
    for %{phase: :active} = duel <- Duels.list(DuelHooks.duels(z)),
        do: %{id: duel.id, players: [duel.challenger, duel.opponent]}
  end

  @doc "Is an aura of Spell4 `spell4_id` on player `guid`?"
  def has_aura?(%__MODULE__{z: z}, guid, spell4_id) do
    z.player_info
    |> get_in([guid, :auras])
    |> Kernel.||(%{})
    |> Enum.any?(fn {_, aura} -> Map.get(aura, :spell4_id) == spell4_id end)
  end

  @doc """
  How many of Item2 `item_id` player `guid` has in the bags; `:unknown` when they cannot be read. (An atom is greater than
  any number: compare with `== 0` or `!= 0`.)
  """
  @spec item_count(t(), non_neg_integer(), non_neg_integer()) :: non_neg_integer() | :unknown
  def item_count(%__MODULE__{z: z}, guid, item_id) do
    with_bags(z, guid, :unknown, &BezgelorWorld.Inventory.item_count(&1, item_id))
  end

  @doc "Has player `guid` a free slot in the bags?"
  def bag_space?(%__MODULE__{z: z}, guid),
    do: with_bags(z, guid, false, &(BezgelorWorld.Inventory.first_free(&1, @bags) != nil))

  defp with_bags(z, guid, unread, fun) do
    case get_in(z.player_info, [guid, :character]) do
      %{id: id} when is_integer(id) -> id |> BezgelorWorld.Inventory.load() |> fun.()
      _ -> unread
    end
  rescue
    _ -> unread
  catch
    :exit, _ -> unread
  end

  @doc "When (`now/1`'s clock) player `guid` last began a cast of their own, not one a proc, a proxy or a script made; nil for none."
  def own_cast_at(%__MODULE__{z: z}, guid) do
    case z.player_info[guid] do
      %{caster: %{pressed_at: at}} -> at
      _ -> nil
    end
  end

  @doc "Is the window of the castMethod 5 spell `spell4_id` open for player `guid`, waiting for the answer?"
  def interaction_open?(%__MODULE__{z: z}, guid, spell4_id) do
    case z.player_info[guid] do
      %{caster: %{pending: pending}} ->
        Enum.any?(pending, fn {_, cast} ->
          match?(%{csi: :waiting, spell4: %{id: ^spell4_id}}, cast)
        end)

      _ ->
        false
    end
  end

  @doc """
  The stacks of Spell4 `spell4_id` on unit `guid` (a player or a creature), those of all its applications
  together (`BezgelorWorld.Spell.Auras`: some spells keep one for each cast): 0 without one.
  """
  def stacks(%__MODULE__{} = ctx, guid, spell4_id) do
    for(%{spell4_id: ^spell4_id} = aura <- live_auras(ctx, guid), do: aura)
    |> BezgelorWorld.Spell.Auras.stack_counts()
    |> Map.get(spell4_id, 0)
  end

  @doc "The share of its speed the strongest Snare on unit `guid` takes (0.0 to 1.0): 0.0 without one."
  def snare(%__MODULE__{} = ctx, guid) do
    for(%{snare: share} <- live_auras(ctx, guid), do: share) |> Enum.max(fn -> 0.0 end)
  end

  defp live_auras(%__MODULE__{z: z, now: now}, guid) do
    auras =
      get_in(z, [Access.key(:player_info), guid, :auras]) ||
        get_in(z, [Access.key(:zone_creatures), Access.key(:creatures), guid, :auras]) || %{}

    for {_, aura} <- auras, not BezgelorWorld.Spell.Auras.expired?(aura, now), do: aura
  end

  @doc "The Creature2 id of the vehicle that flies player `guid` along its route (`BezgelorWorld.VehicleRoutes`), or nil."
  def riding(%__MODULE__{z: z}, guid) do
    case z.player_info[guid] do
      %{taxi: %{creature_id: creature_id}} -> creature_id
      _ -> nil
    end
  end

  @doc "`players` (views) without those a taxi flies along its route."
  def on_foot(ctx, players), do: Enum.filter(players, &(riding(ctx, &1.guid) == nil))

  @doc "The unit id of the vehicle that flies player `guid` along its route, which is another for each ride, or nil."
  def riding_guid(%__MODULE__{z: z}, guid) do
    case z.player_info[guid] do
      %{taxi: %{guid: vehicle}} -> vehicle
      _ -> nil
    end
  end

  @doc "The Creature2 id of the mount player `guid` rides (`{:mount, ...}`, or a mount of its own), or nil."
  def mounted(%__MODULE__{z: z}, guid) do
    case z.player_info[guid] do
      %{mount: %{creature_id: creature_id}} -> creature_id
      _ -> nil
    end
  end

  @doc "The unit id of this ride on `creature_id`, or nil if the player is not riding one."
  def mount_guid(%__MODULE__{z: z}, guid, creature_id) do
    case z.player_info[guid] do
      %{mount: %{creature_id: ^creature_id, guid: ride}} -> ride
      _ -> nil
    end
  end

  @doc "The guid of the mount player `guid` rides, which is another for each ride, or nil."
  def mount_guid(%__MODULE__{z: z}, guid) do
    case z.player_info[guid] do
      %{mount: %{guid: mount}} -> mount
      _ -> nil
    end
  end

  @doc "The unit id of the world vehicle player `guid` sits in (`BezgelorWorld.Zone.VehicleSeats`), or nil."
  def seated_in(%__MODULE__{z: z}, guid) do
    case z.player_info[guid] do
      %{vehicle: %{guid: vehicle}} -> vehicle
      _ -> nil
    end
  end

  @doc "Live players within `range` of `position`."
  # Tested alive, then in range, on the entity and its info before each player's view is built (the
  # view's `alive?` and position are these): the same players, in the same order, as `players/1`
  # filtered, the tests in the same order.
  def players_in_range(%__MODULE__{z: z}, position, range) do
    for {guid, info} <- z.player_info,
        %Entity{} = e <- [z.entities[guid]],
        player_alive?(e, info),
        distance(e.position, position) <= range,
        do: player_view(e, info)
  end

  # No creature notices a player from farther away (m).
  @notice_reach 40.0

  @doc """
  The player the owner notices, by the rules every creature starts a fight by (`CreatureCombat.notice_target/3`:
  level, stealth, faction, sight), or nil. For a unit that does not fight itself. A player who is dead or
  flown by a taxi is not noticed.
  """
  def noticed(%__MODULE__{owner: owner, z: z, now: now}) when is_integer(owner) do
    with %{entity: %{position: position}} = creature <-
           Creatures.get(z.zone_creatures, owner, now) do
      near =
        for {guid, info} <- z.player_info,
            %Entity{} = e <- [z.entities[guid]],
            player_alive?(e, info),
            Map.get(info, :taxi) == nil,
            distance(e.position, position) <= @notice_reach,
            into: %{},
            do: {guid, info}

      if near == %{},
        do: nil,
        else:
          CreatureCombat.notice_target(
            creature,
            BezgelorWorld.Zone.Instance.combat_players(%{z | player_info: near}),
            position
          )
    end
  end

  def noticed(_ctx), do: nil

  # A player's view's `alive?`: some health and no ghost.
  defp player_alive?(%Entity{} = e, info),
    do: (e.health || 0) > 0 and Map.get(info, :ghost) == nil

  @doc """
  Those of `players` (views) that what the owner does can reach: a creature picks nobody in the Void (`BezgelorWorld.Planes`)
  while someone else is there. All of them when there is no one else, or the owner is no creature.
  """
  def within_reach(ctx, players) do
    case reached(ctx, players) do
      [] -> players
      reached -> reached
    end
  end

  @doc """
  The same, and none when they are all in the Void: for what a script does to a player without a cast, which would reach
  it there (a push, an aura, damage nobody deals). `by` is the creature that does it, when the owner is none (a map's
  script).
  """
  def reached(%__MODULE__{owner: owner, z: z}, players, by \\ nil) do
    case get_in(z, [Access.key(:zone_creatures), Access.key(:creatures, %{}), by || owner]) do
      %{} = creature ->
        planes = BezgelorWorld.Planes.own(creature)

        Enum.filter(players, fn %{guid: guid} ->
          BezgelorWorld.Planes.sees?(
            planes,
            BezgelorWorld.Zone.PlayerAuras.planes(z.player_info[guid] || %{})
          )
        end)

      _ ->
        players
    end
  end

  @doc "A random live player within `range` of the owner (or of `position`) whom no taxi flies, or nil."
  def random_player(ctx, range, position \\ nil) do
    center = position || (owner(ctx) || %{})[:position]

    case center && on_foot(ctx, players_in_range(ctx, center, range)) do
      [_ | _] = players -> ctx |> within_reach(players) |> Enum.random()
      _ -> nil
    end
  end

  @doc """
  A player's running challenge `challenge_id`: `%{count, tier, ends_at}` (`ends_at` in system ms), or
  nil when it does not run. For a unit of a housing plot (its `script_data` has the `plot`), nil too when the run
  began on another plot: a residence can have two plugs of one kind.
  """
  def challenge(%__MODULE__{z: z} = ctx, guid, challenge_id) do
    plot = with %{plot: plot} <- spawn_data(ctx), do: plot, else: (_ -> nil)
    BezgelorWorld.Zone.PlayerChallenges.running(z, guid, challenge_id, plot)
  end

  @doc "The challenges of the housing plugs `position` is on (`BezgelorWorld.Zone.HousingPlugs.challenges_at/2`)."
  def plug_challenges(%__MODULE__{z: z}, position),
    do: BezgelorWorld.Zone.HousingPlugs.challenges_at(z, position)

  @doc "Is any player of the zone in combat?"
  def players_in_combat?(%__MODULE__{z: z}), do: MapSet.size(z.players_in_combat) > 0

  @doc """
  Is a boss of this instance fighting: one of the creatures its data names for an encounter
  (`BezgelorData.Instances.encounter_creatures/1`), the minibosses too? Always false on a map without encounters.
  """
  def encounter_running?(%__MODULE__{z: z, world_id: world_id}) do
    bosses = world_id |> Instances.for_world() |> Instances.encounter_creatures()

    bosses != %{} and
      Enum.any?(Creatures.fighters(z.zone_creatures), fn guid ->
        case z.zone_creatures.creatures[guid] do
          %{ai: ai, entity: %{creature_id: id}} -> is_map_key(bosses, id) and AI.in_combat?(ai)
          _ -> false
        end
      end)
  end

  @doc "The phase public event `event_id` is in (also the one it ended in), or nil when it has not started here."
  def public_event_phase(%__MODULE__{z: z}, event_id) do
    case BezgelorWorld.Zone.PublicEvents.summaries(z)[event_id] do
      %{phase: phase} -> phase
      _ -> nil
    end
  end

  @doc "What the zone's residence keeps under `key` (`{:residence_keeps, key, value}`), or nil."
  @spec kept(t(), String.t()) :: term()
  def kept(%__MODULE__{z: z}, key), do: Map.get(get_in(z, [:housing, :residence, Access.key(:garden)]) || %{}, key)

  @doc "Is a player the owner of the residence the zone is?"
  @spec residence_owner?(t(), non_neg_integer()) :: boolean()
  def residence_owner?(%__MODULE__{} = ctx, guid), do: residence_relation(ctx, guid) == :owner

  @doc "What a player is in the residence the zone is (`Housing.Rules.relation/2`), or nil outside one."
  @spec residence_relation(t(), non_neg_integer()) :: :owner | :roommate | :neighbour | :visitor | nil
  def residence_relation(%__MODULE__{z: z}, guid) do
    residence = get_in(z, [:housing, :residence])

    case z.player_info[guid] do
      %{character: %{id: _} = character} when residence != nil ->
        BezgelorWorld.Housing.Residence.relation(residence, character)

      _ ->
        nil
    end
  end

  @doc "The `script_data` the owner creature was spawned with (`{:spawn, ...}`'s option), or nil."
  def spawn_data(%__MODULE__{owner: guid, z: z}) when is_integer(guid) do
    case get_in(z, [Access.key(:zone_creatures), Access.key(:creatures), guid]) do
      %{spawn_def: %{script_data: data}} -> data
      _ -> nil
    end
  end

  def spawn_data(_ctx), do: nil

  @doc "A player's QuestState for `quest_id` (1 accepted, 2 achieved, 3 completed, ...), or nil."
  def quest_state(%__MODULE__{z: z}, guid, quest_id) do
    case get_in(z.player_info, [guid, :quests]) do
      %{quests: quests} -> with %{state: state} <- Map.get(quests, quest_id), do: state
      _ -> nil
    end
  end

  @doc "A player's objective progress for `quest_id` (a list, by objective index), or nil."
  def quest_objectives(%__MODULE__{z: z}, guid, quest_id) do
    case get_in(z.player_info, [guid, :quests]) do
      %{quests: quests} -> with %{objectives: objectives} <- Map.get(quests, quest_id), do: objectives
      _ -> nil
    end
  end

  @doc """
  How many units a player has used in the order QuestObjective `objective_id` asks for (`Zone.PlayerQuests.activated/5`:
  "in this order: 4, 2, 5, 1, 3"). Read in `on_activate`, 0 says that the unit just used was out of turn.
  """
  def used_in_order(%__MODULE__{z: z}, guid, objective_id) do
    case z.player_info[guid] do
      %{activation_orders: %{^objective_id => used}} -> used
      _ -> 0
    end
  end

  @doc "The players (guids) who have one of `quest_ids` in their log, whatever its state."
  def players_on_quests(%__MODULE__{z: z}, quest_ids) do
    for {guid, %{quests: %{quests: quests}}} <- z.player_info,
        Enum.any?(quest_ids, &is_map_key(quests, &1)),
        do: guid
  end

  @doc "The unit a player has selected, as their client last said (`Zone.Instance.set_target/3`), or nil."
  def target(%__MODULE__{z: z}, guid), do: get_in(z.player_info, [guid, :target])

  @doc "Does the player carry item `item_id` in the bags?"
  @spec holds_item?(t(), non_neg_integer(), pos_integer()) :: boolean()
  def holds_item?(%__MODULE__{z: z}, guid, item_id) do
    case get_in(z.player_info, [guid, :character]) do
      %{id: id} when is_integer(id) -> id |> BezgelorWorld.Inventory.load() |> BezgelorWorld.Inventory.item_count(item_id) > 0
      _ -> false
    end
  end

  @doc "Is public event `event_id` running in the zone?"
  @spec public_event_running?(t(), non_neg_integer()) :: boolean()
  def public_event_running?(%__MODULE__{z: z}, event_id),
    do: match?(%{status: :active}, BezgelorWorld.Zone.PublicEvents.summaries(z)[event_id])

  @doc "The WorldZone a player's client last reported (the character's before the first report), or nil."
  def world_zone(%__MODULE__{z: z}, guid) do
    info = z.player_info[guid] || %{}
    info[:world_zone_id] || Map.get(info[:character] || %{}, :world_zone_id)
  end

  @doc "The holdout beacon visible to this participant, or zero if there is none."
  def holdout_beacon(%__MODULE__{z: z}, player, beacon, ids) when is_integer(beacon) and beacon > 0 do
    limited = Map.get(z, :faction_limited, %{})
    faction = get_in(Map.get(z, :player_info, %{}), [player, :character, Access.key(:faction_id)])

    if is_integer(faction) and Map.get(limited, beacon, faction) != faction do
      index = Creatures.units_by_creature(z.zone_creatures)

      Enum.find_value(ids, 0, fn id ->
        Enum.find(Map.keys(Map.get(index, id, %{})), &(limited[&1] == faction))
      end)
    else
      beacon
    end
  end

  def holdout_beacon(_ctx, _player, _beacon, _ids), do: 0

  @doc "A player's quest log (`BezgelorWorld.Quest.QuestLog`), or nil."
  def quest_log(%__MODULE__{z: z}, guid), do: get_in(z.player_info, [guid, :quests])

  @doc "Is a player of path `path` (PathEnum) in the zone?"
  @spec on_path?(t(), 0..3) :: boolean()
  def on_path?(%__MODULE__{z: z}, path),
    do: Enum.any?(z.player_info, fn {_guid, info} -> active_path(info) == path end)

  defp active_path(%{path: %{active: path}}) when is_integer(path), do: path
  defp active_path(info), do: Map.get(Map.get(info, :character) || %{}, :active_path)

  @doc "The ids of the path missions of `types` the player has open (`BezgelorWorld.Zone.PlayerPaths.open_missions/2`)."
  @spec open_path_missions(t(), integer(), [non_neg_integer()]) :: [pos_integer()]
  def open_path_missions(%__MODULE__{z: z}, guid, types) do
    case z.player_info[guid] do
      nil ->
        []

      info ->
        for {row, _progress} <- BezgelorWorld.Zone.PlayerPaths.open_missions(info, types),
            do: row.id
    end
  end

  @doc """
  Has the player's use of creature unit `unit_guid` counted for path mission `mission_id`, in the unit's present life
  (`BezgelorWorld.Zone.PlayerPaths.unit_counted?/3`)? An `on_activate` hook of kind `:activate` or `:plain` runs after
  the mission's count, so it sees its own use.
  """
  def path_unit_counted?(%__MODULE__{z: z, now: now}, guid, mission_id, unit_guid) do
    with %{} = info <- z.player_info[guid],
         %{entity: %{creature_id: creature_id}} = creature <- Creatures.get(z.zone_creatures, unit_guid, now),
         {_key, _period} = ref <- Creatures.unit_ref(creature, creature_id) do
      BezgelorWorld.Zone.PlayerPaths.unit_counted?(info, mission_id, ref)
    else
      _ -> false
    end
  end

  @doc """
  Does `BezgelorWorld.Zone.PlayerQuests.unit_recorded?/2` hold for the player and creature unit
  `unit_guid`? As for `path_unit_counted?/4`, an `on_activate` hook of kind
  `:activate` sees its own use.
  """
  def quest_unit_counted?(%__MODULE__{z: z, now: now}, guid, unit_guid) do
    with %{} = info <- z.player_info[guid],
         %{entity: %{creature_id: creature_id}} = creature <-
           Creatures.get(z.zone_creatures, unit_guid, now),
         {_key, _period} = ref <- Creatures.unit_ref(creature, creature_id) do
      BezgelorWorld.Zone.PlayerQuests.unit_recorded?(info, ref)
    else
      _ -> false
    end
  end

  @doc """
  How long (ms) the player's use of creature unit `unit_guid` for a quest still holds, or nil when none does: until then
  the used unit is out of their view (`BezgelorWorld.Zone.PlayerQuests.unit_expires_in/2`). As for
  `quest_unit_counted?/3`, an `on_activate` hook of kind `:activate` sees its own use.
  """
  def use_expires_in(%__MODULE__{z: z, now: now}, guid, unit_guid) do
    with %{} = info <- z.player_info[guid],
         %{entity: %{creature_id: creature_id}} = creature <-
           Creatures.get(z.zone_creatures, unit_guid, now),
         {_key, _period} = ref <- Creatures.unit_ref(creature, creature_id) do
      BezgelorWorld.Zone.PlayerQuests.unit_expires_in(info, ref)
    else
      _ -> nil
    end
  end

  # -- creatures -------------------------------------------------------------------

  @doc "A creature's entity view, or nil."
  def creature(%__MODULE__{z: z, now: now}, guid) do
    case Creatures.get(z.zone_creatures, guid, now) do
      %{entity: _} = c -> creature_view(c)
      nil -> nil
    end
  end

  @doc "What crowd control holds a creature now: `:incapacitated` (it does not act), `:rooted` (it does not move) or nil."
  def held(%__MODULE__{z: z, now: now}, guid) do
    case z.zone_creatures.creatures[guid] do
      nil ->
        nil

      c ->
        cond do
          CreatureCombat.incapacitated?(c, now) -> :incapacitated
          CreatureCombat.rooted?(c, now) -> :rooted
          true -> nil
        end
    end
  end

  @doc "The pace a creature runs at now, less the strongest Snare on it (m/s), or nil."
  def running_pace(%__MODULE__{z: z, now: now}, guid) do
    with %{} = c <- z.zone_creatures.creatures[guid], do: CreatureCombat.running_pace(c, now)
  end

  @doc "Does a creature stand for a cast of its own now (not over, nor stopped by an interrupt)?"
  def casting?(%__MODULE__{z: z, now: now}, guid) do
    case z.zone_creatures.creatures[guid] do
      %{casting_until: until} when is_integer(until) -> until > now
      _ -> false
    end
  end

  @doc "Has the player's client the creature (it was sent to it, and not taken away since)?"
  @spec sees?(t(), integer(), integer()) :: boolean()
  def sees?(%__MODULE__{z: z}, player, unit) do
    case z.player_info[player] do
      %{connection: connection} -> connection in BezgelorWorld.CreatureViewers.viewers(unit)
      _ -> false
    end
  end

  @doc """
  Milliseconds until a creature that goes round a spline of the client's table (`patrol_path_id`) next passes the node
  with that `eventId` (Spline2Node: a mark retail's server scripts heard), or nil: it is not under way, goes round no
  such spline, or the spline has no such node.
  """
  @spec route_event_in(t(), integer(), pos_integer()) :: non_neg_integer() | nil
  def route_event_in(%__MODULE__{z: z, now: now}, guid, event_id) do
    with %{ai: %AI{patrol_spline: %Spline{} = spline} = ai} <- z.zone_creatures.creatures[guid],
         {elapsed, _t} <- AI.spline_progress(ai, now),
         {:ok, %{nodes: nodes}} <- BezgelorData.Store.get_spline(spline.spline_id),
         index when is_integer(index) <-
           nodes |> Enum.slice(1..-2//1) |> Enum.find_index(&(&1.event_id == event_id)) do
      Spline.next_pass_ms(spline, index, elapsed)
    else
      _ -> nil
    end
  end

  @doc "Live creatures of a Creature2 id."
  def creatures(%__MODULE__{z: z, now: now}, creature_id) do
    for c <- Creatures.list(z.zone_creatures),
        c.entity.creature_id == creature_id,
        c.ai.state != :dead,
        not Map.get(c, :despawned, false),
        do: creature_view(put_in(c.entity.position, CreatureCombat.current_position(c, now)))
  end

  @doc "Live creatures of a Creature2 id as `creatures/2` gives them, found by the id without a walk over the zone."
  def living(%__MODULE__{z: z, now: now}, creature_id) do
    units = Map.get(Creatures.units_by_creature(z.zone_creatures), creature_id, %{})

    for guid <- units |> Map.keys() |> Enum.sort(),
        c = z.zone_creatures.creatures[guid],
        c.ai.state != :dead,
        not Map.get(c, :despawned, false),
        do: creature_view(put_in(c.entity.position, CreatureCombat.current_position(c, now)))
  end

  @doc "The bodies of a Creature2 id that still lie in the zone, the last one spawned at the end."
  def bodies(%__MODULE__{z: z}, creature_id) do
    units = Map.get(Creatures.units_by_creature(z.zone_creatures), creature_id, %{})

    for guid <- units |> Map.keys() |> Enum.sort(),
        c = z.zone_creatures.creatures[guid],
        c.ai.state == :dead,
        not Map.get(c, :despawned, false),
        do: creature_view(c)
  end

  @doc """
  The units (guids) of a Creature2 id that were placed within `range` metres of `{x, z}`, wherever they are now: one that
  fights elsewhere, a body and one waiting to come back count as well.
  """
  def placed_at(%__MODULE__{z: z}, creature_id, {px, pz}, range) do
    for {guid, true} <- Map.get(Creatures.units_by_creature(z.zone_creatures), creature_id, %{}),
        %{spawn_position: {x, _y, z}} <- [z.zone_creatures.creatures[guid]],
        :math.sqrt((x - px) ** 2 + (z - pz) ** 2) <= range,
        do: guid
  end

  @doc "The player unit `guid` was spawned for (`{:spawn, ..., only_for: player}`), or nil for one that is everybody's."
  def own_player(%__MODULE__{z: z}, guid) do
    case z.zone_creatures.creatures[guid] do
      %{spawn_def: %{only_for: player}} -> player
      _ -> nil
    end
  end

  @doc """
  The units of a fight that still stand: the live creatures of these Creature2 ids, without the script's own.

  A unit of a raid or a dungeon that has died stays dead when the group is defeated, unless the fight's script
  brings it back. So a script that waits for the last of several units, or that changes when one of them has
  fallen, asks here and does not count deaths in its own state, which a reset empties.
  """
  def standing(%__MODULE__{owner: owner} = ctx, creature_ids) do
    for id <- creature_ids, c <- living(ctx, id), c.guid != owner, do: c
  end

  @doc "Live creatures within range of a position."
  def creatures_in_range(%__MODULE__{z: z, now: now}, position, range),
    do: z.zone_creatures |> Creatures.in_range(position, range, false, now) |> Enum.map(&creature_view/1)

  @doc "How long (ms) a use of creature unit `guid` holds for the player who used it (`Zone.Creatures.life_ms/1`)."
  def use_ms(%__MODULE__{z: z}, guid), do: Creatures.life_ms(z.zone_creatures.creatures[guid] || %{})

  @doc "Unit ids this script spawned with `tag` (still alive or not yet despawned)."
  def spawned(%__MODULE__{spawned: spawned}, tag), do: Map.get(spawned, tag, [])

  @doc "Is player `guid` in a jump, by the rule a spell row that a jump avoids asks (`Zone.Jump`)?"
  @spec jumping?(t(), non_neg_integer()) :: boolean()
  def jumping?(%__MODULE__{z: z}, guid), do: BezgelorWorld.Zone.Jump.jumping?(get_in(z.player_info, [guid, :jump]))

  @doc "The owner creature's threat list as `[{guid, threat}]`, highest first."
  def threat(%__MODULE__{owner: guid} = ctx) when is_integer(guid), do: threat(ctx, guid)
  def threat(_ctx), do: []

  @doc "The threat list of creature `guid`, as `threat/1` gives the owner's."
  def threat(%__MODULE__{z: z}, guid) do
    case z.zone_creatures.creatures[guid] do
      %{ai: %{threat_table: threat}} -> threat |> Enum.sort_by(fn {_, t} -> -t end)
      _ -> []
    end
  end

  @doc """
  The owner creature's threat list without the pets on it (a Tier 8 Geist, `Zone.Creatures.take_threat/5`): the
  players as `[{guid, threat}]`, highest first.
  """
  def player_threat(%__MODULE__{z: z} = ctx),
    do: ctx |> threat() |> Enum.filter(fn {unit, _threat} -> is_map_key(z.player_info, unit) end)

  @doc """
  The unit that tanks the owner creature (or creature `guid`), never a pet, or nil (`Zone.Creatures.tank/3`). For a
  mechanic that picks or spares the tank; one that is aimed where the creature fights takes its target itself
  (`unit/2`).
  """
  def tank(%__MODULE__{z: z, owner: owner}, guid \\ nil),
    do: Creatures.tank(z.zone_creatures, guid || owner, z.player_info)

  @doc "The player or the creature with this guid (what a creature fights can be a pet), or nil."
  def unit(ctx, guid), do: player(ctx, guid) || creature(ctx, guid)

  @doc """
  Unit ids of the players in the fight with the owner creature: whoever would have something of its kill
  (`BezgelorWorld.Group.ZoneHooks.in_fight/3`), wherever they are in the zone.
  """
  def in_fight(%__MODULE__{z: z, owner: guid, now: now}) when is_integer(guid),
    do: BezgelorWorld.Group.ZoneHooks.in_fight(z, guid, now)

  def in_fight(_ctx), do: []

  # -- views -----------------------------------------------------------------------

  @doc false
  def player_view(%Entity{} = e, info) do
    character = Map.get(info, :character, %{})

    %{
      guid: e.guid,
      type: :player,
      creature_id: nil,
      character_id: Map.get(character, :id),
      name: Map.get(character, :name) || e.name,
      position: e.position,
      rotation: e.rotation,
      level: e.level,
      faction: (Map.get(info, :pvp_team) && BezgelorWorld.Pvp.Rules.team_faction(info.pvp_team)) || Map.get(character, :faction_id),
      team: Map.get(info, :pvp_team),
      race: Map.get(character, :race),
      class: Map.get(character, :class),
      path: Map.get(character, :active_path),
      health: e.health,
      max_health: e.max_health,
      health_pct: pct(e.health, e.max_health),
      alive?: player_alive?(e, info),
      # (the unit the player has selected, ClientEntitySelect; nil for none)
      target: Map.get(info, :target),
      # (its client can still be on the loading screen)
      arriving?: BezgelorWorld.Zone.Arrival.arriving?(info),
      # (a taxi or a world vehicle carries it: the ride moves the player, not its own client)
      carried?: Map.get(info, :taxi) != nil or Map.get(info, :vehicle) != nil,
      # (the crowd-control states on the player: 20 Tether, 24 Subdue, ...)
      cc_states: for({_, %{cc_state: cc}} when is_integer(cc) <- Map.get(info, :auras) || %{}, uniq: true, do: cc)
    }
  end

  @doc false
  def creature_view(%{entity: e, ai: ai} = c) do
    %{
      guid: e.guid,
      type: :creature,
      creature_id: e.creature_id,
      name: e.name,
      display_info: Map.get(e, :display_info),
      position: e.position,
      rotation: e.rotation,
      level: e.level,
      faction: e.faction,
      health: e.health,
      max_health: e.max_health,
      health_pct: pct(e.health, e.max_health),
      alive?: ai.state != :dead and (e.health || 0) > 0,
      in_combat?: ai.state == :combat,
      ai_state: ai.state,
      # (the spell it was created in is over for everybody: `{:thaw, who}`)
      thawed?: Map.get(c, :thawed) == true,
      target: Map.get(ai, :target_guid),
      # (the residence's plot whose plug it came with; nil for all others)
      plot: get_in(Map.get(c, :spawn_def) || %{}, [:housing, :plot]),
      # (its QuestChecklistIdx: the bit a checklist objective counts it by)
      checklist_idx: Map.get(Map.get(c, :spawn_def) || %{}, :quest_checklist_idx),
      # (that plot's world socket, by which the client knows whose residence the unit is in; nil for all others)
      socket_id: Map.get(Map.get(c, :spawn_def) || %{}, :socket_id),
      # (the player whose pet it is; nil for all others)
      pet_owner: get_in(Map.get(c, :spawn_def) || %{}, [:pet, :owner]),
      # (the unit whose script brought it in, and until when it is busy with a cast, monotonic ms)
      add_of: Map.get(Map.get(c, :spawn_def) || %{}, :add_of),
      casting_until: Map.get(c, :casting_until),
      # (the one player a script's unit is there for, `only_for:`)
      only_for: (Map.get(c, :spawn_def) || %{})[:only_for],
      spawn_position: Map.get(c, :spawn_position),
      # (the facing it was spawned with: yaw, pitch, roll)
      spawn_rotation: Creatures.spawn_rotation((Map.get(c, :spawn_def) || %{})[:rotation])
    }
  end

  defp pct(health, max) when is_integer(health) and is_integer(max) and max > 0, do: health * 100 / max
  defp pct(_health, _max), do: 0.0

  @doc false
  def distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
