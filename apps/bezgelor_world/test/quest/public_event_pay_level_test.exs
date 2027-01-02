defmodule BezgelorWorld.Quest.PublicEventPayLevelTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:start, id, _ctx), do: [{:public_event, :start, id}]
  def on_signal(:finish, id, _ctx), do: [{:public_event, :complete, id, :success}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.PublicEventPayLevelTest do
  @moduledoc """
  An open-world public event pays a member by their level, but at most 4 levels above its own
  (`PublicEvent.Rewards.pay_level/2`): credits, experience and gear alike. The events' levels are data
  (`public_event_levels.json`). World bosses and the events of dungeons, adventures and expeditions have none and pay by
  the member's level. What an event paid is read from the wallet, the bags and the packets after a run in a real zone.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag :database

  import BezgelorDb.DataCase, only: [account_with_character: 0]

  alias BezgelorData.Store
  alias BezgelorDb.Inventory
  alias BezgelorWorld.Loot.{BossBags, Seed}
  alias BezgelorWorld.PublicEvent.{Definitions, Rewards}
  alias BezgelorWorld.Quest.PublicEventPayLevelTest.Driver

  @credits 1
  @class 1
  # Pay nothing: the Dueling Pit's two and the rite of a solo quest.
  @no_pay [375, 379, 577]

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    Seed.put!(1)
    on_exit(fn -> Seed.clear() end)
  end

  defp open_world, do: for({_, d} <- Definitions.all(), Map.get(d, :scope) != :instance, do: d)

  test "every open-world event has a level, but the world bosses and those that pay nothing" do
    without = for d <- open_world(), not is_map_key(d, :level), do: d.id
    assert Enum.sort(without) == Enum.sort(BossBags.events() ++ @no_pay)
    for id <- @no_pay, do: assert(Definitions.get(id).no_reward)

    # (a level for an event that is not there, or for one of a dungeon, an adventure or an expedition)
    assert Map.keys(Definitions.levels()) -- Enum.map(open_world(), & &1.id) == []
    for {id, level} <- Definitions.levels(), do: assert(level in 1..50, "#{id}: #{level}")
  end

  test "no open-world event brings a creature whose level could be the player's" do
    # (a wide range of levels in its row: such a unit stands at its captured spawn's level or at the event's)
    wide =
      for d <- open_world(),
          specs = [Map.get(d, :spawns, []), Map.values(Map.get(d, :objective_spawns, %{}))],
          %{creature_id: id} <- List.flatten(specs),
          {:ok, %{minLevel: lo, maxLevel: hi}} <- [Store.get_creature_full(id)],
          hi - lo > 5,
          uniq: true,
          do: {d.id, id}

    assert Enum.sort(wide) == [{142, 31_792}, {484, 49_949}]
  end

  test "a member's level counts up to 4 above the event's" do
    for {level, paid} <- [{5, 5}, {6, 6}, {10, 10}, {11, 10}, {50, 10}],
        do: assert(Rewards.pay_level(level, %{level: 6}) == paid)

    assert Rewards.pay_level(50, %{}) == 50
    assert Rewards.pay_level(50, %{level: 50}) == 50
  end

  # `id` as its definition has it, but near the player and with nothing but its script to begin and end it.
  defp plain(id) do
    definition = Definitions.get(id)
    assert definition != %{id: id}

    Map.merge(definition, %{
      start: %{kind: :script},
      anchor: {0.0, 0.0, 0.0},
      radius: 60.0,
      units: [],
      spawns: [],
      objective_spawns: %{},
      phase_spawns: %{},
      thresholds: [0, 0, 0]
    })
  end

  # What a member of `level` has after `id` ended well: `{credits, experience, [item level of each piece]}`.
  defp paid(id, level) do
    {account, character} = account_with_character()

    zone =
      start_zone(public_events: [plain(id)], scripts: [{:map, :all, Driver, nil}])

    enter(zone, connection(),
      id: character.id,
      position: {3.0, 0.0, 3.0},
      character: [level: level, class: @class, account_id: account.id]
    )

    collect_packets(200)
    :ok = trigger(zone, "Driver", :on_signal, [:start, id])
    await_packet(:server_public_event_start, 3_000)
    :ok = trigger(zone, "Driver", :on_signal, [:finish, id])
    await_packet(:server_public_event_end)
    # (experience is told only below level 50: `Quest.Experience`)
    if level < 50, do: await_packet(:server_experience_gained)
    assert eventually(fn -> money(character) > 0 end, 3_000), "no credits"
    collect_packets(300)

    finished = Enum.find(activity(zone, :public_events).finished, &(&1.id == id))
    tier = Map.fetch!(finished.medals, character.id)

    pieces =
      for item <- Inventory.get_items(character.id, :bag),
          {:ok, row} <- [BezgelorData.get_item(item.item_id)],
          do: row.required_level || 0

    assert script_errors(zone) == []
    {tier, money(character), pieces}
  end

  defp money(character), do: Map.get(Inventory.money(character.id), @credits, 0)

  defp credits(tier, level) do
    {:currency, @credits, n} = List.keyfind(Rewards.for_event(tier, level), :currency, 0)
    n
  end

  # The Ultrabot (154) is an event of level 6.
  for {level, as} <- [{6, 6}, {10, 10}, {11, 10}, {50, 10}] do
    test "an event of level 6 pays a level #{level} as one of level #{as}" do
      assert {tier, credits, pieces} = paid(154, unquote(level))
      assert credits == credits(tier, unquote(as))
      assert tier == 3 and pieces != []
      assert Enum.all?(pieces, &(&1 <= unquote(as) + 2)), inspect(pieces)
    end
  end

  test "an event of level 45 pays a level 50 as one of level 49, and one of a level 50 zone in full" do
    assert {tier, credits, _} = paid(256, 50)
    assert credits == credits(tier, 49)
    assert {tier, credits, _} = paid(588, 50)
    assert credits == credits(tier, 50)
  end

  test "a world boss and an expedition pay by the member's level" do
    for {id, level} <- [{150, 50}, {590, 50}, {95, 50}, {95, 20}] do
      assert {tier, credits, _} = paid(id, level)
      assert credits == credits(tier, level), "#{id} at #{level}"
    end
  end

  test "the Vitara Elemental of event 484 comes at the event's level" do
    d = Definitions.get(484)
    zone = start_zone(public_events: [%{d | anchor: {0.0, 0.0, 0.0}}])
    enter(zone, connection(), id: 9_484, position: {3.0, 0.0, 3.0}, character: [level: 13])
    await_packet(:server_public_event_start, 3_000)

    assert [elemental] =
             eventually(
               fn ->
                 case creatures_of(zone, 49_949, {0.0, 0.0, 0.0}, 60.0) do
                   [_] = one -> one
                   _ -> false
                 end
               end,
               3_000
             )

    assert elemental.entity.level == d.level
  end
end
