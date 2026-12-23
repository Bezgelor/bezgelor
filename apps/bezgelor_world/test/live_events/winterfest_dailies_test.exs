defmodule BezgelorWorld.LiveEvents.WinterfestDailiesTest do
  @moduledoc """
  The 12 Winterfest city dailies (quest category 69) and the units they need
  (`docs/design/live-events.md`, "Winterfest"): the givers, receivers and the creature or object
  targets their steps name, from `apps/bezgelor_data/priv/data/designed_live_event_spawns.json`
  under `events.winterfest.spawns`.

  Unlike the mall's units these stand in the open world (Illium, world 22, and Thayd, world 51),
  so `BezgelorWorld.Zone.LiveEventHooks.sync/1` puts them up while Winterfest is on and takes
  them down while it is off.

  Quests: Dicey Deliveries 9758 (Exile) / 9759 (Dominion), Snowblower Stoppage 10034 (Dominion)
  / 10035 (Exile), Plushie Panic 10414 (Dominion) / 10415 (Exile), Consumerism Converts 10416
  (Dominion) / 10417 (Exile), Rising Returns 10418 (Dominion) / 10432 (Exile) and Skinflint
  Savings 10447 (Dominion) / 10448 (Exile).

  Not these: "To the Lofty Outlet" 9829/9830 (already placed: its receiver and its teleporter)
  and Commercial Caroling 10459/10460.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{QuestLog, Relations}
  alias BezgelorWorld.Zone.{Creatures, LiveEventHooks, VisibilityGates}

  @illium 22
  @thayd 51

  # Quest -> the faction whose capital it is played in (client Quest2 questPlayerFactionEnum:
  # 0 is Exile, 1 Dominion; the Exile quest's receiver stands in Thayd).
  @quests %{
    9758 => :exile,
    9759 => :dominion,
    10_034 => :dominion,
    10_035 => :exile,
    10_414 => :dominion,
    10_415 => :exile,
    10_416 => :dominion,
    10_417 => :exile,
    10_418 => :dominion,
    10_432 => :exile,
    10_447 => :dominion,
    10_448 => :exile
  }

  # The giver and receiver creature ids of each quest, from Creature2 questIdGiven00-24 and
  # questIdReceive00-24: 67511 gives and receives both Dicey Deliveries quests, 70909 both
  # Snowblower Stoppage quests, and one row each gives and receives each of the rest.
  @givers %{
    9758 => [67_511],
    9759 => [67_511],
    10_034 => [70_909],
    10_035 => [70_909],
    10_414 => [72_417],
    10_415 => [72_417],
    10_416 => [72_263],
    10_417 => [72_264],
    10_418 => [72_334],
    10_432 => [72_335],
    10_447 => [72_416],
    10_448 => [72_518]
  }

  @receivers %{
    9758 => [67_511],
    9759 => [67_511],
    10_034 => [70_909],
    10_035 => [70_909],
    10_414 => [72_417],
    10_415 => [72_417],
    10_416 => [72_263],
    10_417 => [72_264],
    10_418 => [72_334],
    10_432 => [72_335],
    10_447 => [72_416],
    10_448 => [72_518]
  }

  # The creature and object targets the 12 dailies need in the city, from their objectives'
  # `data` and `targetGroupIdRewardPane` (QuestObjective, TargetGroup type 1):
  #   * Dicey Deliveries: the Delivery Worker's Uniform (67652 Exile, 67866 Dominion) and the
  #     Package Recipients 67660, 67671, 67674, 67676 (Thayd) and 67677, 67867-67869 (Illium);
  #   * Snowblower Stoppage: the Snowblower Power Suit (70902 Dominion, 72523 Exile) and the
  #     Winterfest Snowblower (70903);
  #   * Plushie Panic: the Runaway Plushies 72197, 72198, 72231-72234;
  #   * Consumerism Converts: the Vigilant Proselytizer 72248 (Illium) and the Concerned Wood
  #     Watcher 72257 (Thayd);
  #   * Rising Returns: the Failed Delivery 72269 (Illium) and 72283 (Thayd);
  #   * Skinflint Savings: the Hesitant Customers 72379, 72388, 72389 (Illium) and 72519-72521
  #     (Thayd).
  @targets [
    # Dicey Deliveries
    67_652,
    67_866,
    67_660,
    67_671,
    67_674,
    67_676,
    67_677,
    67_867,
    67_868,
    67_869,
    # Snowblower Stoppage
    70_902,
    72_523,
    70_903,
    # Plushie Panic
    72_197,
    72_198,
    72_231,
    72_232,
    72_233,
    72_234,
    # Consumerism Converts
    72_248,
    72_257,
    # Rising Returns
    72_269,
    72_283,
    # Skinflint Savings
    72_379,
    72_388,
    72_389,
    72_519,
    72_520,
    72_521
  ]

  @people Enum.uniq(List.flatten(Map.values(@givers)))

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)
    Application.delete_env(:bezgelor_world, :live_event_overrides)

    on_exit(fn ->
      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    :ok
  end

  defp capital(:dominion), do: @illium
  defp capital(:exile), do: @thayd

  # The units a player with no quest to hand in does not see: the event leaves them for the others
  # (`Zone.LiveEventHooks`).
  defp kept_back(state) do
    state
    |> Map.get(:event_hand_ins, %{})
    |> VisibilityGates.hand_in_hidden(QuestLog.new())
  end

  # The event's units a world puts up, for a player with no quest to hand in: the real hook applied to
  # an empty zone of it.
  defp placed(world_id) do
    {state, _added} =
      LiveEventHooks.sync(%{
        zone_id: world_id,
        instance_id: 1,
        zone_creatures: %Creatures{world_id: world_id}
      })

    kept = kept_back(state)

    for {guid, %{spawn_def: %{live_event: _}} = unit} <- state.zone_creatures.creatures,
        not MapSet.member?(kept, guid),
        do: unit.entity.creature_id
  end

  describe "the givers and receivers of the 12 dailies" do
    test "each stands in the capital of its faction while Winterfest is on" do
      LiveEvents.override("winterfest", :on)

      for {quest_id, faction} <- @quests do
        world = capital(faction)
        ids = placed(world)

        for creature_id <- Map.fetch!(@givers, quest_id) ++ Map.fetch!(@receivers, quest_id) do
          assert creature_id in ids,
                 "quest #{quest_id} (#{faction}): creature #{creature_id} is not placed in world #{world}"
        end
      end
    end

    test "none of them stands while Winterfest is off" do
      LiveEvents.override("winterfest", :off)

      for world <- [@illium, @thayd] do
        ids = placed(world)

        for creature_id <- @people do
          refute creature_id in ids,
                 "creature #{creature_id} stands in world #{world} with the event off"
        end
      end
    end
  end

  describe "the units the dailies' steps use" do
    test "every one has at least one unit placed in a capital while the event is on" do
      LiveEvents.override("winterfest", :on)

      ids = placed(@illium) ++ placed(@thayd)

      for creature_id <- @targets do
        assert creature_id in ids,
               "creature #{creature_id} is needed by the Winterfest dailies and is placed in no capital"
      end
    end

    test "each names a real creature row" do
      for creature_id <- Enum.uniq(@people ++ @targets) do
        assert {:ok, creature} = Store.get_creature_full(creature_id), "creature #{creature_id}"

        assert Map.get(creature, :localizedTextIdName, 0) > 0,
               "creature #{creature_id} has no name"
      end
    end
  end

  describe "the units in a real zone" do
    @describetag :database

    # The unit ids standing in a zone for a player with no quest to hand in, by creature.
    defp standing({world_id, instance_id}) do
      case BezgelorWorld.ProcessLookup.whereis(
             BezgelorWorld.ZoneRegistry,
             {world_id, instance_id}
           ) do
        nil ->
          %{}

        pid ->
          state = :sys.get_state(pid)
          kept = kept_back(state)

          for {guid, c} <- state.zone_creatures.creatures,
              not MapSet.member?(kept, guid),
              reduce: %{} do
            acc -> Map.update(acc, c.entity.creature_id, 1, &(&1 + 1))
          end
      end
    end

    test "the zone spawns every unit the dailies rely on, and none of them is reached while it is off" do
      LiveEvents.override("winterfest", :on)

      wanted =
        for world <- [@illium, @thayd], into: %{} do
          ids = LiveEvents.spawn_defs(world) |> Enum.map(& &1.creature_id) |> Enum.uniq()
          {world, Enum.filter(@people ++ @targets, &(&1 in ids))}
        end

      for {world, needed} <- wanted do
        assert needed != [], "world #{world} places none of the dailies' units"

        key = start_zone(world_id: world, instance_id: 1)

        # One look at the zone per check: each copies the whole capital.
        shown = fn ->
          units = standing(key)
          Enum.filter(needed, &is_map_key(units, &1))
        end

        LiveEvents.override("winterfest", :off)
        eventually(fn -> shown.() == [] end, 30_000)
        assert shown.() == [], "these stand in world #{world} with the event off"

        LiveEvents.override("winterfest", :on)
        eventually(fn -> shown.() == needed end, 30_000)

        assert needed -- shown.() == [],
               "these are in world #{world}'s spawn data and the zone spawned none of them"

        LiveEvents.override("winterfest", :off)
      end
    end
  end

  describe "the client tables this list is built from" do
    test "each quest's givers and receivers are the creature rows named here" do
      for {quest_id, _faction} <- @quests do
        assert Relations.givers(quest_id) == Map.fetch!(@givers, quest_id),
               "quest #{quest_id} givers"

        assert Relations.receivers(quest_id) == Map.fetch!(@receivers, quest_id),
               "quest #{quest_id} receivers"
      end
    end

    test "each quest is a level 10 to 15 daily of category 69" do
      for {quest_id, _faction} <- @quests do
        assert {:ok, quest} = Store.get_quest(quest_id)
        assert Map.get(quest, :questCategoryId) == 69, "quest #{quest_id} category"
        assert Map.get(quest, :questRepeatPeriodEnum) == 1, "quest #{quest_id} is not a daily"
        assert Map.get(quest, :conLevel) in 10..15, "quest #{quest_id} level"
      end
    end
  end
end
