defmodule BezgelorWorld.Quest.PublicEventZonePayTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}, count}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: count}]

  def on_signal(_name, _data, _ctx), do: :ok

  # What a script says at the end stands above the pay of an event with a reward of its own.
  @impl true
  def on_public_event_finish(_event, _result, _ctx),
    do: [{:packet, :players, %BezgelorProtocol.Packets.World.ServerUnitInUse{unit_id: 1, in_use: true}}]
end

defmodule BezgelorWorld.Quest.PublicEventZonePayTest do
  @moduledoc """
  A public event other than the SuperMall's, finished in a real zone instance by a character of the database,
  and what it pays: the ordinary reward of `PublicEvent.Rewards.for_event/2` (experience and credits) through
  the zone's reward path, `finish_out`, `apply_item` and the quest store. The event is 154 (the Ultrabot,
  proximity, one unit); its wallet, bags, OmniBit balance and ledger are read from the database.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The database is used (the sandbox): the tag keeps these out with --exclude database.
  @moduletag :database

  import BezgelorDb.DataCase, only: [account_with_character: 0]

  alias BezgelorDb.{AccountCurrencies, Inventory}
  alias BezgelorProtocol.Packets.World.ServerChannelUpdateLoot
  alias BezgelorWorld.Loot.Seed
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.PublicEventZonePayTest.Spawner

  @ultrabot 12_526
  @credits 1
  @event 154
  # The loot seed fixes the event's gear draw (key {:event_reward, 154, class}), so the reward is the same in every run.
  @seed 1
  @class 1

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

    Seed.put!(@seed)
    on_exit(fn -> Seed.clear() end)

    {account, character} = account_with_character()
    {:ok, account: account, character: character}
  end

  defp ultrabot_def do
    %{
      "id" => 154,
      "start" => %{"kind" => "proximity"},
      "anchor" => [0.0, 0.0, 0.0],
      "radius" => 40,
      "units" => [%{"objective" => 371, "creature_ids" => [@ultrabot]}],
      "cooldown_ms" => 600_000,
      # The thresholds are the test's, not the event's: the contribution of the kill and the objective (20)
      # reaches gold here, so the medal pays a gold reward (the zone's own units carry no max health to score hits).
      "thresholds" => [5, 10, 20]
    }
  end

  defp zone(own \\ %{}) do
    events = Definitions.parse(%{"events" => [Map.merge(ultrabot_def(), own)]}) |> Map.values()

    start_zone(
      public_events: events,
      scripts: [{:map, :all, Spawner, nil}]
    )
  end

  defp spawn_units(zone, creature_id, position) do
    before = creatures_of(zone, creature_id, position, 60.0) |> Enum.map(& &1.entity.guid)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, position, 1}])
    (creatures_of(zone, creature_id, position, 60.0) |> Enum.map(& &1.entity.guid)) -- before
  end

  test "a public event other than the SuperMall's pays its designed credits to the wallet, with no item, OmniBit or ledger row",
       %{account: account, character: character} do
    id = character.id
    zone = zone()
    [bot] = spawn_units(zone, @ultrabot, {5.0, 0.0, 5.0})

    player =
      enter(zone, connection(),
        id: id,
        position: {3.0, 0.0, 3.0},
        character: [level: 20, class: @class, account_id: account.id]
      )

    await_packet(:server_public_event_start, 3_000)
    damage(zone, bot, player, 10_000_000)
    await_packet(:server_public_event_end)
    await_packet(:server_experience_gained)

    # The member's reward, read from the zone's finished event and the database: gold (the test's thresholds,
    # see ultrabot_def), 8108 credits (Rewards.for_event(3, 20): difficulty 5 at level 20), one gear item
    # (the loot seed fixes the draw, so it is the same in every run), no OmniBit and no ledger row.
    # 8108 is Rewards.for_event(3, 20): difficulty 5 (cash x25) times 20 ^ 1.93 = 325.
    # 57171 is a client item (items.json: quality 4, required level 19, item type 16); the gold tier's gear
    # draw always gives one item (p 1.0) and gives it quality 4 when the seed's draw falls under the 20% upgrade.
    list = activity(zone, :public_events)
    finished = Enum.find(list.finished, &(&1.id == @event))
    assert finished, "the event did not finish: #{inspect(list.finished)}"

    assert Map.fetch!(finished.medals, id) == 3
    assert Map.get(Inventory.money(id), @credits, 0) == 8108

    assert id |> Inventory.get_items(:bag) |> Enum.map(&{&1.item_id, &1.quantity}) == [
             {57_171, 1}
           ]

    assert AccountCurrencies.balance(account.id, 6) == 0
    assert AccountCurrencies.transactions(account.id) == []
    assert script_errors(zone) == []
  end

  test "an event with a reward of its own (`end_reward`) pays that, and more for each objective it names that succeeded",
       %{account: account, character: character} do
    # Pikefall Expedition's gold, with the kill (371) in the place of its bonus and an objective that never succeeds.
    own = %{
      "end_reward" => %{
        "medals" => %{
          "gold" => [%{"gear" => 4}, %{"item" => 83_755}, %{"currency" => 2, "amount" => 1500}]
        },
        "objectives" => %{
          "371" => [%{"item" => 83_755}, %{"currency" => 2, "amount" => 630}],
          "9999" => [%{"currency" => 2, "amount" => 7}]
        }
      }
    }

    id = character.id
    zone = zone(own)
    [bot] = spawn_units(zone, @ultrabot, {5.0, 0.0, 5.0})

    player =
      enter(zone, connection(),
        id: id,
        position: {3.0, 0.0, 3.0},
        character: [level: 20, class: @class, account_id: account.id]
      )

    await_packet(:server_public_event_start, 3_000)
    damage(zone, bot, player, 10_000_000)
    await_packet(:server_public_event_end)
    # The script's end first, then the pay (await_packet drops what comes before).
    await_packet(:server_unit_in_use)
    await_packet(:server_experience_gained)

    # A line in the loot chat for the sum, and no credits.
    loot = await_packet(:server_channel_update_loot)
    assert loot == BezgelorProtocol.ClientOracle.encode(ServerChannelUpdateLoot, %ServerChannelUpdateLoot{currency_id: 2, amount: 2130})
    assert Map.get(Inventory.money(id), 2, 0) == 2130
    assert Map.get(Inventory.money(id), @credits, 0) == 0
    items = Inventory.get_items(id, :bag)

    assert items |> Enum.filter(&(&1.item_id == 83_755)) |> Enum.map(& &1.quantity) |> Enum.sum() ==
             2

    assert [%{item_id: gear}] = Enum.reject(items, &(&1.item_id == 83_755))
    assert {:ok, %{quality_id: 4}} = BezgelorData.get_item(gear)
    assert script_errors(zone) == []
  end
end
