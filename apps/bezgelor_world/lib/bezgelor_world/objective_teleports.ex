defmodule BezgelorWorld.ObjectiveTeleports do
  @moduledoc """
  Quest steps that move the player where nothing in the client data does
  (`apps/bezgelor_data/priv/data/objective_teleports.json`; bez-8ta3): a "Use the Teleporter" step
  whose pad has no partner in `eldan_teleporters.json`, the Ship Controls that launch a transport
  ship, a portal whose activate spell is Activate only. The arkship's `objective_teleports`
  (`BezgelorWorld.Tutorial.Arkship`) is the same idea for one map; this table is the open world's.

  An entry is keyed by

    * an **objective** (`"objective"`): the move happens when the objective completes for the
      player (its progress reaches its maximum), whatever completed it; or
    * an **exit unit** (`"creature"`): the move happens when the unit's activation succeeds, only
      while the entry's `quest` is in the player's log (with `quest` null, for anyone: a door and
      the way back out of it). A unit has one entry per quest, besides those for one place (`from`, below): one portal can serve two quests
      that return their players to different places (the Psionic Portal 52961 of "Psychic Rescue
      in Progress", Dominion 9063 and Exile 9122). The entry of a quest in the log wins over the
      unit's entry for anyone (`quest` null), which serves a player with none of its quests. With
      `"achieved": true` the entry holds only while that quest waits for its hand-in: the Escape Rift
      54352 of "Power by Proxy" takes a player who leaves early back to where they came in, and one who
      is done to the quest's receiver.

  A unit can be both: the step of a quest whose objective entry names it (`"used_unit"`, the
  Ship Controls 39962 of "Last Resistance", or the objective's own unit), and an exit unit for
  anyone. A player who holds that quest with that step still to do is moved by the step alone
  (when its objective completes, after the steps before it), never by the entry for anyone too:
  one use, one move. Once the step is done (the quest achieved and not yet handed in, or
  completed), or for a player who never took it, the unit's entry for anyone moves them: nothing
  else would (retest A7 step 3, the Navigation Controls 46980 with A Daring Escape achieved).

  An exit unit's entry can name a challenge (`"challenge"`) whose race passes the door. It is read when the unit's
  activation succeeds: the door carries nobody while that challenge runs for them, and arriving by it is not walking into
  the challenge's start place (`BezgelorWorld.Zone.PlayerChallenges.by_door/3`). Walking into a door
  (`BezgelorWorld.Zone.PortalPads`) does not read it. The Secret Doors of Mount Tempest: the race up the mountain has
  its start marker 28 m from the lower one and its finish 4 m from the upper one.

  An exit unit's entry can lead the players of a faction elsewhere (`to_faction`, by faction id, for a unit with an
  activate spell): the Dustrunner's Hull Door (29385) has a hold for each side.

  An exit unit's entry can be for the unit at one place only (`"from"`, a WorldLocation2; `placed/4`): the Psionic
  Portals in the two camps lead in, those of the same Creature2 in the Mind of the Globellum lead out. It serves anyone who
  can use that unit, and comes before the creature's other entries.

  Its destination (`to`) is a WorldLocation2 (`world_location`) or an explicit world, zone,
  position and yaw; `"loading_screen": false` cuts to it without the client's loading screen, for a place near enough
  to be loaded already. The destination's zone is information (`world_zone`), not part of the
  teleport, as for the Eldan Teleporters: the client reports the zone it enters
  (ClientZoneChange), which credits EnterZone objectives. In another world that the server has
  no zone map for, it is the zone the player arrives in (`BezgelorProtocol.Teleport`): the
  client reported zone 0 on arriving in Palaver Point.

  Designed (docs/design/designed-values.md, "Objective teleports"); every entry says how its
  destination was derived. Missing file: no entries.
  """

  require Logger

  alias BezgelorData.Store
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Quest.Info

  @file_name "objective_teleports.json"
  # QuestState Achieved and Completed (BezgelorWorld.Quest.QuestLog).
  @achieved 2
  @completed 3

  @type entry :: %{
          optional(:objective) => non_neg_integer(),
          optional(:creature) => non_neg_integer(),
          quest: non_neg_integer() | nil,
          from: map() | nil,
          achieved: boolean(),
          to: map(),
          label: String.t() | nil,
          challenge: non_neg_integer() | nil,
          pressed: boolean(),
          to_faction: %{non_neg_integer() => map()}
        }

  @doc """
  The entries whose objective completed between two quest logs of a player (`old_log` and
  `new_log`, QuestLogs or nil): an objective counts once, when its progress reaches its maximum.
  """
  @spec completed(map() | nil, map() | nil, map()) :: [entry()]
  def completed(old_log, new_log, table \\ all()) do
    old_quests = quests(old_log)
    new_quests = quests(new_log)

    for {quest_id, entries} <- table.by_quest,
        new = Map.get(new_quests, quest_id),
        new != nil,
        old = Map.get(old_quests, quest_id),
        old != new,
        {:ok, info} <- [Info.get(quest_id)],
        {objective, index} <- Enum.with_index(info.objectives),
        entry = Enum.find(entries, &(&1[:objective] == objective.id)),
        entry != nil,
        done?(new, index, objective),
        not done?(old, index, objective),
        do: entry
  end

  @doc "The entry that moves a player when objective `objective_id` completes, or nil."
  @spec for_objective(non_neg_integer(), map()) :: entry() | nil
  def for_objective(objective_id, table \\ all()) do
    table.by_quest
    |> Map.values()
    |> List.flatten()
    |> Enum.find(&(&1.objective == objective_id))
  end

  @doc """
  The exit entry of a unit of Creature2 `creature_id` for a player with `log` (a QuestLog or
  nil), or nil: the
  unit's entry for a quest in the log (the lowest quest id when the log holds several; an `achieved`
  one only while that quest is achieved and not handed in), else
  its entry for anyone, unless the unit is the step of a quest in the log whose objective is
  still to do (an objective entry's `used_unit`: that step moves the player when it completes).
  """
  @spec exit_unit(non_neg_integer(), map() | nil, map()) :: entry() | nil
  def exit_unit(creature_id, log, table \\ all()) do
    held = quests(log)

    for_quest =
      held
      |> Map.keys()
      |> Enum.sort()
      |> Enum.find_value(fn quest_id ->
        entry = Map.get(table.units, {creature_id, quest_id})
        if entry != nil and now?(entry, held[quest_id]), do: entry
      end)

    cond do
      for_quest != nil -> for_quest
      on_step?(creature_id, held, table) -> nil
      true -> Map.get(table.units, {creature_id, nil})
    end
  end

  # A unit this near an entry's `from` marker is that entry's.
  @from_reach 10.0

  @doc "The entry for the unit of Creature2 `creature_id` that stands at `position` of world `world_id` (`from`), or nil."
  @spec placed(non_neg_integer(), non_neg_integer(), tuple(), map()) :: entry() | nil
  def placed(creature_id, world_id, {x, y, z}, table \\ all()) do
    table.placed
    |> Map.get(creature_id, [])
    |> Enum.find(fn %{from: %{world_id: world, position: {fx, fy, fz}}} ->
      world == world_id and
        :math.sqrt((x - fx) ** 2 + (y - fy) ** 2 + (z - fz) ** 2) <= @from_reach
    end)
  end

  defp now?(%{achieved: true}, quest), do: match?(%{state: @achieved}, quest)
  defp now?(_entry, _quest), do: true

  @doc "The quests Creature2 `creature_id` is an exit unit of (not its entry for anyone)."
  @spec exit_quests(non_neg_integer(), map()) :: [non_neg_integer()]
  def exit_quests(creature_id, table \\ all()),
    do: for({{^creature_id, quest}, _entry} <- table.units, quest != nil, do: quest)

  @doc "`entry` as it serves a player of `faction` (a faction id or nil): its `to_faction` place, if it has one."
  @spec for_faction(entry(), non_neg_integer() | nil) :: entry()
  def for_faction(%{to_faction: places} = entry, faction) when is_map_key(places, faction),
    do: %{entry | to: places[faction]}

  def for_faction(entry, _faction), do: entry

  # Spell4Effects effectType of Teleport (`dataBits00` the WorldLocation2).
  @teleport_effect 65

  @doc """
  Does using a unit of Creature2 `creature_id` move the player by the unit's own activate spell (a
  Teleport effect, the client's own data)? The Hull Door of Fortune's Fool (24438, Spell4 38645 to
  WorldLocation2 17979) needs no entry here: it is a door all the same, and stays one after a quest
  counted its use.
  """
  @spec teleport_spell?(non_neg_integer()) :: boolean()
  def teleport_spell?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        for(
          i <- 0..3,
          spell = Map.get(creature, :"spell4IdActivate0#{i}") || 0,
          spell != 0,
          effect <- Store.get_spell4_effects(spell),
          do: Map.get(effect, :effectType)
        )
        |> Enum.member?(@teleport_effect)

      _ ->
        false
    end
  end

  # Does the player hold a quest whose step, a use of this unit, is still to do? A step done
  # (the quest achieved, waiting for its hand-in) moves nobody again.
  defp on_step?(creature_id, held, table) do
    table
    |> Map.get(:step_units, %{})
    |> Map.get(creature_id, [])
    |> Enum.any?(fn {quest_id, objective_id} ->
      case Map.get(held, quest_id) do
        %{state: @completed} -> false
        nil -> false
        quest -> not step_done?(quest, quest_id, objective_id)
      end
    end)
  end

  defp step_done?(quest, quest_id, objective_id) do
    with {:ok, info} <- Info.get(quest_id),
         index when is_integer(index) <-
           Enum.find_index(info.objectives, &(&1.id == objective_id)) do
      done?(quest, index, Enum.at(info.objectives, index))
    else
      _ -> false
    end
  end

  defp quests(%{quests: quests}) when is_map(quests), do: quests
  defp quests(_), do: %{}

  defp done?(nil, _index, _objective), do: false

  defp done?(quest, index, objective),
    do:
      Enum.at(Map.get(quest, :objectives) || [], index, 0) >= max(Info.max_progress(objective), 1)

  @doc """
  The table: `%{by_quest: %{quest_id => [entry]}, units: %{{creature_id, quest_id | nil} => entry},
  step_units: %{creature_id => [{quest_id, objective_id}]}, placed: %{creature_id => [entry]}}` (`step_units`: the units
  objective entries name as their step's, `used_unit`; `placed`: the entries for a unit at one place, `placed/4`).
  """
  @spec all() :: map()
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        table = load()
        :persistent_term.put({__MODULE__, :all}, table)
        table

      table ->
        table
    end
  end

  @doc false
  def parse(%{"teleports" => list}) when is_list(list) do
    entries =
      for e <- list, to = destination(e["to"]), to != nil do
        to = if e["to"]["loading_screen"] == false, do: Map.put(to, :loading_screen, false), else: to

        %{
          objective: e["objective"],
          creature: e["creature"],
          quest: e["quest"],
          from: destination(e["from"]),
          achieved: e["achieved"] == true,
          to: to,
          label: e["label"],
          challenge: e["challenge"],
          pressed: e["pressed"] == true,
          to_faction: to_faction(e["to_faction"])
        }
      end

    {placed, entries} = Enum.split_with(entries, & &1.from)

    %{
      by_quest:
        entries
        |> Enum.filter(& &1.objective)
        |> Enum.reject(& &1.creature)
        |> Enum.group_by(& &1.quest),
      units: for(e <- entries, e.creature, into: %{}, do: {{e.creature, e.quest}, e}),
      placed: Enum.group_by(placed, & &1.creature),
      step_units:
        for(
          %{"objective" => o, "used_unit" => unit, "quest" => q} = e <- list,
          is_integer(o) and is_integer(unit) and is_integer(q) and is_nil(e["creature"]),
          destination(e["to"]) != nil,
          reduce: %{},
          do: (acc -> Map.update(acc, unit, [{q, o}], &Enum.uniq([{q, o} | &1])))
        )
    }
  end

  def parse(_), do: %{by_quest: %{}, units: %{}, step_units: %{}, placed: %{}}

  defp to_faction(%{} = places) do
    for {faction, to} <- places,
        to = destination(to),
        into: %{},
        do: {String.to_integer(faction), to}
  end

  defp to_faction(_), do: %{}

  defp destination(%{"world_location" => id}) when is_integer(id) do
    case Teleport.world_location(id) do
      {:ok, %{zone_id: zone} = l} -> l |> Map.delete(:zone_id) |> with_zone(zone)
      :error -> nil
    end
  end

  defp destination(%{"world_id" => world, "position" => [x, y, z]} = to) do
    %{
      world_id: world,
      position: {x / 1, y / 1, z / 1},
      rotation: {(to["yaw"] || 0) * :math.pi() / 180, 0.0, 0.0}
    }
    |> with_zone(to["zone_id"])
  end

  defp destination(_), do: nil

  defp with_zone(l, zone) when is_integer(zone) and zone > 0, do: Map.put(l, :world_zone, zone)
  defp with_zone(l, _zone), do: l

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      parse(json)
    else
      error ->
        Logger.warning("[Teleport] No objective teleports (#{path}): #{inspect(error)}")
        parse(nil)
    end
  end
end
