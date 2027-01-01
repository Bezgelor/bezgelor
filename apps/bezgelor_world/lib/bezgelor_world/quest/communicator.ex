defmodule BezgelorWorld.Quest.Communicator do
  @moduledoc """
  Communicator calls (CommunicatorMessages.tbl, NexusForever
  `CommunicatorMessage` / `GlobalQuestManager`), as the client runs them
  (decompiled client, see docs/research/2026-10-10-quest-objectives.md):

    * Rows **without** Flags & 1 are started by the client itself: it indexes
      them by WorldZone, level, reputation and quests, and re-checks them on
      zone change, level up and every ServerQuestStateChange. When a call
      that delivers a quest is shown, the client marks the quest Mentioned and
      sends ClientCommunicatorAction {QuestId, Engaged 1} (Engaged 0 when a
      Mentioned quest stops being valid). The player accepts from the call:
      ClientQuestAccept with no item, and no quest giver nearby.
    * Rows **with** Flags & 1 are started by the server
      (ServerCommunicatorMessage {Id, CheckConditions}); the client drops them
      otherwise, and with CheckConditions re-checks the row itself. Carbine's
      scripts sent them; here they are sent when the player enters the row's
      WorldZone (`server_calls/3`), e.g. "Reporting for Duty" (7057, Northern
      Wilds, while the quest is unknown). A row with no WorldZone that
      delivers a quest waited on a script event we don't have; it is sent when
      the player enters the zone `@call_zones` gives it, else the delivered
      quest's own WorldZone (Quest2 `worldZoneId`, `call_zone/1`), a designed reading. Without it a quest
      only such a call Mentions is never offered: "Research, Interrupted"
      (5548, Auroria) has no giver but the communicator-only Director Kalea
      25088, and its giver offers a flag-0x400 quest such as "Yeti
      Extermination" (4536) only once Mentioned (`Info.needs_mention?/1`).
    * A server-started row that the touch of a unit rings (`BezgelorWorld.Zone.SpeedPads.calls/0`) does not
      ring in its zone: call 3633 offers "A Purer Form" (7434) when the player touches a Pure Loftite
      Crystal (`touch_call?/2`), as recorded, not on entering Shardspire Canyon.

  `meets?/2` is the client's condition check (0x14043d3d0), in its order:
  world, WorldZone, class, race, faction, level, quest conditions
  (`quest_condition?/3`: a state, or an objective of a quest in progress),
  prerequisite, and whether the delivered quest is one the player could take
  (`:deliverable?`). Reputation isn't modelled (no reputation rows in the
  starting zones). NexusForever's `Meets` compares MinLevel against MaxLevel
  and reads every quest condition as a QuestState; both differ from the client
  and aren't copied.

  A quest with Quest2 flag 0x400 (`Info.needs_mention?/1`) is offered by its
  giver only once a call has made it Mentioned. When the tester command
  `/c quest prep` completes a quest without its steps, the calls those steps
  would have rung are counted as heard (`in_progress_deliveries/3`,
  `BezgelorWorld.Zone.PlayerQuests.mention_missed_calls/3`).
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog, UncountedSteps}

  # Server-started rows without a zone, and the WorldZone they ring in (designed): Avra Darkos' call for "Freedom at
  # Snowshadow" (5315), in the Junction Snowshadow Cave, where its prisoners are.
  @call_zones %{2201 => 1365}
  # How far over or under all places of its quest a player may be for such a call to ring (m, designed): the client tells
  # zones apart by the map alone, so a cave deep under the quest's zone counts as that zone.
  @call_height 150.0
  @server_triggered 0x01
  @quest_conditions [{:quest00, :state00}, {:quest01, :state01}, {:quest02, :state02}]

  @type player :: %{
          optional(:world_id) => non_neg_integer(),
          optional(:zones) => [non_neg_integer()],
          optional(:height) => float() | nil,
          level: non_neg_integer(),
          class: non_neg_integer() | nil,
          race: non_neg_integer() | nil,
          faction: non_neg_integer() | nil,
          log: QuestLog.t(),
          meets_prerequisite: (non_neg_integer() -> boolean())
        }

  @doc "Messages (rows) that deliver `quest_id`."
  @spec delivering(non_neg_integer()) :: [map()]
  def delivering(quest_id), do: Map.get(index().delivers, quest_id, [])

  @doc "Whether a communicator call delivers `quest_id` (NexusForever `IsQuestMentioned`)."
  @spec delivered?(non_neg_integer()) :: boolean()
  def delivered?(quest_id), do: delivering(quest_id) != []

  @doc """
  Whether a call that delivers `quest_id` meets the player's conditions, so the
  quest may be accepted without a quest giver (NexusForever `QuestAdd`). The
  player's location isn't checked (the client checked it when it showed the
  call; the player may have walked on since).
  """
  @spec offers?(non_neg_integer(), player()) :: boolean()
  def offers?(quest_id, player) do
    player = player |> Map.delete(:world_id) |> Map.delete(:zones)
    Enum.any?(delivering(quest_id), &meets?(&1, player))
  end

  @doc """
  Server-started calls (Flags & 1) for a player entering WorldZone `zones`
  (the zone and its parents) of world `world_id` that meet its conditions:
  `[message_id]`. Only calls that deliver a quest: once taken (or Mentioned)
  the quest stops being deliverable, so they play once; calls with only a
  message (e.g. 5351 on entering Deradune) would repeat at every entry.
  """
  @spec server_calls(non_neg_integer(), [non_neg_integer()], player()) :: [non_neg_integer()]
  def server_calls(world_id, zones, player) do
    player = Map.merge(player, %{world_id: world_id, zones: zones})

    for zone <- zones,
        m <- Map.get(index().server_by_zone, zone, []),
        f(m, :questIdDelivered) != 0,
        in_height?(m, world_id, Map.get(player, :height)),
        meets?(m, player),
        # Its quest would be refused (`QuestLog.accept/3`, `:step_not_counted`).
        UncountedSteps.offerable?(f(m, :questIdDelivered)),
        uniq: true,
        do: m.id
  end

  # Is a player at height `y` near enough to the places of the quest of row `m`? Asked only of a row that rings in its
  # quest's zone by our choice (`call_zone/1`): "The Warden" (4802) rang in the Skittering Grotto of Algoroc, 290 m under
  # the Noxbane Prison Camp (#4253). A quest with no place in the world has nothing to measure from.
  defp in_height?(m, world_id, y) when is_number(y) do
    with true <- f(m, :worldZoneId) == 0 and not is_map_key(@call_zones, m.id),
         {:ok, info} <- Info.get(f(m, :questIdDelivered)),
         [_ | _] = heights <-
           for(
             o <- info.objectives,
             id <- o.locations,
             {:ok, %{worldId: ^world_id, position1: height}} <- [Store.get_world_location(id)],
             do: height
           ) do
      y >= Enum.min(heights) - @call_height and y <= Enum.max(heights) + @call_height
    else
      _ -> true
    end
  end

  defp in_height?(_m, _world_id, _y), do: true

  @doc "Does server-started call `call_id`, which the touch of a unit rings, meet the player's conditions?"
  @spec touch_call?(non_neg_integer(), player()) :: boolean()
  def touch_call?(call_id, player) do
    case Map.get(index().by_touch, call_id) do
      nil -> false
      m -> meets?(m, player)
    end
  end

  @doc "Is there a server-started call (Flags & 1) with one of these WorldZones (a zone and its parents)?"
  @spec server_rows_in?([non_neg_integer()]) :: boolean()
  def server_rows_in?(zones),
    do: Enum.any?(zones, &(Map.get(index().server_by_zone, &1, []) != []))

  @doc "The client's condition check for a row (fields absent from `player` aren't checked)."
  @spec meets?(map(), map()) :: boolean()
  def meets?(m, player) do
    log = Map.get(player, :log, QuestLog.new())

    checks = [
      fn ->
        f(m, :worldId) == 0 or not Map.has_key?(player, :world_id) or
          f(m, :worldId) == player.world_id
      end,
      fn ->
        f(m, :worldZoneId) == 0 or not Map.has_key?(player, :zones) or
          f(m, :worldZoneId) in player.zones
      end,
      fn -> f(m, :classId) == 0 or f(m, :classId) == Map.get(player, :class) end,
      fn -> f(m, :raceId) == 0 or f(m, :raceId) == Map.get(player, :race) end,
      fn -> f(m, :factionId) == 0 or f(m, :factionId) == Map.get(player, :faction) end,
      fn -> f(m, :maxLevel) == 0 or Map.get(player, :level, 1) <= f(m, :maxLevel) end,
      fn -> f(m, :minLevel) == 0 or Map.get(player, :level, 1) >= f(m, :minLevel) end,
      fn ->
        Enum.all?(@quest_conditions, fn {q, st} -> quest_condition?(log, f(m, q), f(m, st)) end)
      end,
      fn ->
        f(m, :prerequisiteId) == 0 or
          Map.get(player, :meets_prerequisite, fn _ -> false end).(f(m, :prerequisiteId))
      end,
      # The client's "quest deliverability" check (0x14043d650): the delivered
      # quest must be one the player could take.
      fn ->
        f(m, :questIdDelivered) == 0 or
          Map.get(player, :deliverable?, fn _ -> true end).(f(m, :questIdDelivered))
      end
    ]

    Enum.all?(checks, & &1.())
  end

  @doc """
  A row's quest condition (`quest00`-`quest02` with `state00`-`state02`) as the client reads it
  (0x14043d870). `state` is not a QuestState: with `s` the client's state of the quest (0 when it
  isn't in the log; Mentioned, Abandoned and Ignored read as 0), it is

    * 5-10: objective `state - 5` is complete, 14-19: objective `state - 14` isn't, both only while
      the quest is Accepted or Achieved (FUN_1405510d0, `QuestLog.objective_complete?/3`);
    * 11: the quest can be taken (`s` 0 or Botched, or Completed with Quest2 flag 0x20 or a repeat
      period); 12: Accepted or Achieved; 13: Achieved or Completed;
    * anything else: `s` equals it (0 not in the log, 1 Accepted, 2 Achieved, 3 Completed, 4 Botched).

  Quest 0 is no condition; a quest the client doesn't know fails. So a call that waits on an objective
  of a quest (Levian Bay's 2624: "objective 0 of 5959 complete", delivering 5960) rings only while that
  quest is in progress: once it is Completed, `s` is 3 and the condition is false.
  """
  @spec quest_condition?(QuestLog.t(), non_neg_integer(), non_neg_integer()) :: boolean()
  def quest_condition?(_log, 0, _state), do: true

  def quest_condition?(log, quest_id, state) do
    case Info.get(quest_id) do
      {:ok, info} ->
        s = QuestLog.quest_state(log, quest_id) || 0
        s = if s in [5, 6, 7], do: 0, else: s

        cond do
          s in [1, 2] and state in 5..10 ->
            QuestLog.objective_complete?(log, quest_id, state - 5)

          s in [1, 2] and state in 14..19 ->
            not QuestLog.objective_complete?(log, quest_id, state - 14)

          state == 11 ->
            s in [0, 4] or (s == 3 and (Info.retakeable?(info) or Info.repeat_period(info) != 0))

          state == 12 ->
            s in [1, 2]

          state == 13 ->
            s in [2, 3]

          true ->
            s == state
        end

      :error ->
        false
    end
  end

  @doc """
  The quests that calls would have delivered while `quest_id` was in progress, for a quest completed
  without those steps (the tester command `/c quest prep`): the rows that deliver a quest and wait on
  `quest_id`, checked (`meets?/2`, the player's location aside) against each step of the quest
  (`QuestLog.progress_views/2`). `player_for` builds the player for a step's log (the delivered quest's
  prerequisites are read against it too). Quests already in `log` are left out.

  In play the client rings these itself: it re-checks the rows that wait on a quest whenever a
  ServerQuestStateChange (0x1405fb670) or ServerQuestObjectiveUpdate (0x1405fb830) for it arrives
  (0x14043b4e0), and a call it shows marks its quest Mentioned (0x1405fca00, ClientCommunicatorAction).
  Prep jumps the quest from Accepted to Achieved to Completed with no objective updates, so a call that
  waits on an objective never rings, and a quest with Quest2 flag 0x400 (`Info.needs_mention?/1`) is
  then never offered by its giver.
  """
  @spec in_progress_deliveries(non_neg_integer(), QuestLog.t(), (QuestLog.t() -> map())) :: [
          non_neg_integer()
        ]
  def in_progress_deliveries(quest_id, log, player_for) do
    case Map.get(index().by_quest, quest_id, []) do
      [] ->
        []

      rows ->
        players =
          for view <- QuestLog.progress_views(log, quest_id),
              do: view |> player_for.() |> Map.drop([:world_id, :zones])

        for m <- rows,
            delivered = f(m, :questIdDelivered),
            QuestLog.quest_state(log, delivered) == nil,
            Enum.any?(players, &meets?(m, &1)),
            UncountedSteps.offerable?(delivered),
            uniq: true,
            do: delivered
    end
  end

  defp f(m, key), do: Map.get(m, key, 0)

  @doc """
  The WorldZone whose entry rings server-started row `m` (`server_calls/3`), or nil: its own
  `worldZoneId`; for a row with none that delivers a quest whose giver waits for a call (Quest2
  flag 0x400, `Info.needs_mention?/1`), the quest's Quest2 `worldZoneId` (designed,
  docs/design/designed-values.md, Quests: "Communicator calls with no WorldZone"). A client-started
  row, a row of neither, a quest its giver offers without a call (e.g. "Deadstar Annihilation" 3780:
  its call 2220 is not needed, and ringing it with the needed ones hid them), a quest with no zone
  and a test or deleted quest (its title starts with "[") have none. A row that a touch rings
  (`BezgelorWorld.Zone.SpeedPads.calls/0`) still has its zone here, but entering it does not ring it.
  A row in `@call_zones` rings in the zone given there, whatever its quest.
  """
  @spec call_zone(map()) :: non_neg_integer() | nil
  def call_zone(m) do
    cond do
      (f(m, :flags) &&& @server_triggered) == 0 -> nil
      f(m, :worldZoneId) != 0 -> f(m, :worldZoneId)
      is_map_key(@call_zones, m.id) -> @call_zones[m.id]
      f(m, :questIdDelivered) != 0 -> quest_zone(f(m, :questIdDelivered))
      true -> nil
    end
  end

  defp quest_zone(quest_id) do
    with {:ok, quest} <- Store.get_quest(quest_id),
         {:ok, info} <- Info.get(quest_id),
         true <- Info.needs_mention?(info),
         zone when is_integer(zone) and zone > 0 <- Map.get(quest, :worldZoneId),
         false <- test_quest?(quest) do
      zone
    else
      _ -> nil
    end
  end

  defp test_quest?(quest) do
    case BezgelorData.get_text(Map.get(quest, :localizedTextIdTitle) || 0) do
      {:ok, "[" <> _} -> true
      {:ok, title} when is_binary(title) -> false
      _ -> true
    end
  end

  @doc "Build the index the calls read, now, not in the first zone to ask (`BezgelorWorld.Warmup`)."
  @spec warm() :: :ok
  def warm do
    index()
    :ok
  end

  @doc "Drop the cached index (after reloading static data)."
  def reset, do: :persistent_term.erase({__MODULE__, :index})

  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        rows = Store.list(:communicator_messages)
        touched = MapSet.new(BezgelorWorld.Zone.SpeedPads.calls())

        delivering = Enum.filter(rows, &(f(&1, :questIdDelivered) != 0))

        index = %{
          delivers: Enum.group_by(delivering, &f(&1, :questIdDelivered)),
          # Rows that deliver a quest, by each quest they wait on.
          by_quest:
            for(
              m <- delivering,
              {q, _} <- @quest_conditions,
              f(m, q) != 0,
              uniq: true,
              do: {f(m, q), m}
            )
            |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)),
          by_touch: for(m <- rows, m.id in touched, into: %{}, do: {m.id, m}),
          server_by_zone:
            for(m <- rows, m.id not in touched, (zone = call_zone(m)) != nil, do: {zone, m})
            |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        }

        if rows != [], do: :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end
end
