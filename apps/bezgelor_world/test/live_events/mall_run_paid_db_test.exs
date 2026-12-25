defmodule BezgelorWorld.LiveEvents.MallRunPaidDbTest do
  @moduledoc """
  A complete paid SuperMall run in a real zone instance, checked through the database: one character
  (a row of the characters table, its currency in `character_currencies`) plays the run from the
  greeter to the Main Event's last kill and leaves; ColdCash is read with `BezgelorDb.Inventory.money/1`
  before the run, after it, after leaving, and after a second run in a re-entered instance.

  The run is the zone test's: the greeting, the stations the run drew (each played by
  `BezgelorWorld.MallRunStations`), the Main Event's stages. The quest store is the database store for
  this test (`BezgelorWorld.Quest.DbStore`), so the pay is written where a live server writes it.
  Expected, with `pay` the ColdCash of the medal the run has (read from the zone after the run, by
  `Stations.medal_pay/1`): 0, then `pay` after the first run, `pay` after leaving, then `pay + second`
  after the second run. A gold run also puts the Winterfest Bonus Bag (85134) in the bags, and the bag
  opens; a run with full bags mails the bag (`ItemRewards`, the existing rule for a reward item), and the
  mailed bag, once claimed, opens the same way.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The database is used (the sandbox): the tag keeps these out with --exclude database.
  @moduletag :database

  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorWorld.Zone.InstanceSupervisor
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias BezgelorDb.Inventory
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Zone.Instance

  # A run plays up to five stations in a zone, and a test plays two runs.
  @moduletag timeout: 900_000
  # Two ticks of the zone (a second pay would be applied within them). A negative check ("paid once") has no
  # state to poll for, so it waits these two ticks and then reads the balance.
  @two_ticks 2_100

  @mall 3094
  @event 679
  @cold_cash 9

  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085
  @showroom 49_113
  @showroom_gather 4578
  @ferris 4_567
  @bargain 4_609
  @bargain_marker 49_199
  @plushies 4_485
  @plushie 68_341
  @four_minutes 4_608
  @far_from_the_store {560.9, -908.1, 119.0}
  @main 4577
  @turret 72_396
  @bots [68_469, 68_472]
  @probe 68_468

  setup do
    # A station that a run may draw but that no test can play fails here, by name.
    Stations.check!()

    # The zone's writes and the test's are one database connection, shared as the mall's own tests share it.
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

    # The default roles and permissions, as the production seeds write them (the Player role is Signature).
    ExUnit.CaptureIO.capture_io(fn -> BezgelorDb.Release.seed() end)

    {account, character} = account_with_character(%{})
    make_free(account)
    {:ok, account: account, character: character}
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_303,
      scripts: Stations.zone_scripts(),
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id), do: (objective(zone, id) || %{})[:status]

  # ColdCash as the database holds it for the character.
  defp cold_cash(character_id), do: Map.get(Inventory.money(character_id), @cold_cash, 0)

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  defp kill(zone, player, unit), do: damage(zone, unit.entity.guid, player, 100_000_000)

  defp clear_stage(zone, player, creatures, stage, count) do
    units =
      eventually(
        fn ->
          found = Enum.flat_map(creatures, &alive(zone, &1))
          length(found) >= count and found
        end,
        8_000
      ) ||
        flunk(
          "stage #{stage}: #{count} of #{inspect(creatures)} never stood: #{inspect(running(zone))}"
        )

    assert length(units) == count,
           "stage #{stage}: #{length(units)} units stand, the stage counts #{count}"

    for unit <- units, do: kill(zone, player, unit)

    if stage != 5062, do: await_status(zone, stage, :succeeded)
  end

  # A run of the Ferris Wheel Heights alone: its steps are the only goals it offers. Its capture step and the
  # Mall Slank goal are won, so the run has 500 points: silver against thresholds 360, 480 and 540.
  defp zone_ferris_only do
    start_definition_zone(Stations.with_finished(Stations.definition(), [@ferris]))
  end

  # The Ferris Wheel Heights and the Bargain Basement: a pool of 500 bonus points. The Basement's clock
  # runs out and its bobbleheads are not gathered, so the run has 300 + 200 = 500 points: bronze against
  # thresholds 400, 600 and 700.
  defp zone_ferris_and_basement do
    start_definition_zone(Stations.with_finished(Stations.definition(), [@ferris, @bargain]))
  end

  defp start_definition_zone(definition) do
    start_zone(
      world_id: @mall,
      instance_id: 4_303,
      public_events: [definition],
      scripts: Stations.zone_scripts(),
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  # The run's stations in the drawn order, then the Main Event. The Basement is played late: its clock is
  # failed once it runs, and its plushies are taken without the bobbleheads.
  defp play_two_stations(zone, player) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)
    move(zone, player, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    assert Enum.sort(Stations.drawn_in_zone(zone)) == Enum.sort([@ferris, @bargain]),
           "the run drew #{inspect(Stations.drawn_in_zone(zone))}"

    for station <- Stations.drawn_in_zone(zone) do
      if station == @ferris,
        do: :ok = Stations.win(zone, @ferris, player),
        else: play_bargain_late(zone, player)
    end

    await_status(zone, @showroom_gather, :active)
    play_main_event(zone, player)
  end

  defp play_bargain_late(zone, player) do
    move(zone, player, wl(@bargain_marker))
    await_status(zone, 4_609, :succeeded)
    await_status(zone, @plushies, :active)
    await_status(zone, @four_minutes, :active)
    run_out(zone, @four_minutes, 600_000)
    await_status(zone, @four_minutes, :failed)

    plushies = alive(zone, @plushie)
    assert length(plushies) >= 40, "only #{length(plushies)} Golden Plushies stand in the store"

    for unit <- Enum.take(plushies, 40) do
      move(zone, player, @far_from_the_store)
      move(zone, player, unit.entity.position)
    end

    await_status(zone, @plushies, :succeeded, 15_000)
  end

  # A time limit is over: its start is set back by that much (as the station-down test does it).
  defp run_out({world_id, instance_id}, clock, ms) do
    path = [
      Access.key!(:public_events),
      Access.key!(:events),
      @event,
      Access.key!(:objectives),
      clock
    ]

    Instance.via_tuple(world_id, instance_id)
    |> GenServer.whereis()
    |> :sys.replace_state(fn state ->
      update_in(state, path, &%{&1 | activated_at: &1.activated_at - ms})
    end)
  end

  defp play_ferris_only(zone, player) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)
    move(zone, player, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    assert Stations.drawn_in_zone(zone) == [@ferris],
           "the run drew #{inspect(Stations.drawn_in_zone(zone))}"

    :ok = Stations.win(zone, @ferris, player)
    await_status(zone, @showroom_gather, :active)
    play_main_event(zone, player)
  end

  defp play_run(zone, player) do
    play_until_showroom(zone, player)
    play_main_event(zone, player)
  end

  defp play_until_showroom(zone, player) do
    play_stations(zone, player, :all)
    await_status(zone, @showroom_gather, :active)
  end

  # The greeting, then the first `n` stations of the drawn run (`:all` of them), each when the run
  # comes to it. Returns the ids of the stations played.
  defp play_stations(zone, player, n) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)

    move(zone, player, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    Stations.play_drawn(zone, player, [], n)
  end

  # `during_main` runs once the Main Event is active, before its kills.
  defp play_main_event(zone, player, during_main \\ fn -> :ok end) do
    move(zone, player, wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)
    during_main.()

    clear_stage(zone, player, [@turret], 5060, 4)
    clear_stage(zone, player, @bots, 5061, 2)
    clear_stage(zone, player, [@probe], 5062, 1)

    assert eventually(fn -> running(zone) == nil end, 8_000) ||
             flunk("the Main Event's last kill did not end the run: #{inspect(running(zone))}")
  end

  # A lost connection (the zone's :DOWN, or a logout that is not a portal): the player goes on the zone's `away`
  # list, and the run stays until the empty instance unloads (no map script resets it).
  defp disconnect(zone, player) do
    before = Instance.player_count(zone)
    assert {:ok, _entity} = Instance.leave(zone, player)

    assert eventually(fn -> Instance.player_count(zone) == before - 1 end, 5_000) ||
             flunk(
               "the lost connection left #{Instance.player_count(zone)} players, not #{before - 1}"
             )
  end

  defp leave(zone, player) do
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived its player")
  end

  test "a complete run pays in the database, and a second run after leaving pays as much again",
       %{character: character} do
    id = character.id
    assert cold_cash(id) == 0

    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_run(zone, player)
    {medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the first run (#{medal}) paid #{cold_cash(id)} in the database, not #{pay}")

    leave(zone, player)
    assert cold_cash(id) == pay, "leaving changed ColdCash to #{cold_cash(id)}"

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_run(zone, player)
    {_medal, second} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == pay + second end, 5_000) ||
             flunk("the second run left ColdCash at #{cold_cash(id)}, not #{pay + second}")

    leave(zone, player)
    assert cold_cash(id) == pay + second
    assert script_errors(zone) == []
  end

  # The Winterfest Bonus Bag (gold) and the Winterfest Promotional Pack (silver), and the Failed Craft that
  # fills the bags (it does not stack, so each one takes a slot).
  @bonus_bag 85_134
  @filler 81_889

  # A run won gold: the stations, every bonus goal they have open, and the Main Event.
  defp gold_run(zone, player) do
    play_until_showroom(zone, player)

    for {goal, goal_status} <- Stations.win_bonuses(zone) do
      assert goal_status == :succeeded, "bonus #{goal} is #{inspect(goal_status)}, not won"
    end

    play_main_event(zone, player)
    assert {:gold, 30} = Stations.medal_pay(zone)
  end

  defp bags(id), do: Inventory.get_items(id, :bag)
  defp bag_count(id), do: Enum.count(bags(id), &(&1.item_id == @bonus_bag))

  # Fills every free bag slot with the filler, as `/c item fill` does (`BezgelorWorld.Inventory`).
  defp fill_bags(id) do
    {:ok, _} = BezgelorWorld.Inventory.commit(fill(BezgelorWorld.Inventory.load(id)))
  end

  defp fill(model) do
    case BezgelorWorld.Inventory.create(model, @filler, 1, :quest) do
      {:ok, model} -> fill(model)
      {:error, :item_inventory_full} -> model
    end
  end

  # Opens the bag in the character's bags as the client does (`Salvage.use_item/2`): the bag is gone and
  # one of its contents is in the bags.
  defp open_bag(id, character_name) do
    bag =
      id
      |> BezgelorWorld.Inventory.load()
      |> BezgelorWorld.Inventory.items()
      |> Enum.find(&(&1.item_id == @bonus_bag))

    c = %{id: id, name: character_name, level: 20}

    assert {:ok, _packets, [{gear, 1}]} =
             BezgelorWorld.Crafting.Salvage.use_item(c, %{
               location: bag.location,
               bag_index: bag.index,
               item_guid: bag.id
             })

    assert bag_count(id) == 0, "the opened bag is still in the bags"
    gear
  end

  test "a gold run puts the Winterfest Bonus Bag in the database, and the bag opens", %{
    character: character
  } do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    gold_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 30 end, 5_000) ||
             flunk("the gold run paid #{cold_cash(id)} ColdCash, not 30")

    assert eventually(fn -> bag_count(id) == 1 end, 5_000) ||
             flunk("the gold run left #{bag_count(id)} bonus bags in the database, not 1")

    gear = open_bag(id, character.name)
    assert bag_count(id) == 0
    assert BezgelorWorld.Inventory.item_count(BezgelorWorld.Inventory.load(id), gear) == 1

    leave(zone, player)
    assert script_errors(zone) == []
  end

  test "a gold run with full bags mails the bag, and the mailed bag opens once it is claimed", %{
    character: character
  } do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    # Full bags: the run's pay is the same, but the bag cannot be given, so it is mailed (`ItemRewards`).
    fill_bags(id)
    gold_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 30 end, 5_000) ||
             flunk("the gold run paid #{cold_cash(id)} ColdCash, not 30")

    assert bag_count(id) == 0, "a full bag holds the bonus bag"

    mail =
      eventually(
        fn ->
          Enum.find(BezgelorDb.Mail.list_all(id), fn m ->
            Enum.any?(m.attachments, &(&1.item_id == @bonus_bag))
          end)
        end,
        5_000
      ) || flunk("the bonus bag was not mailed: #{inspect(BezgelorDb.Mail.list_all(id))}")

    attachment = Enum.find(mail.attachments, &(&1.item_id == @bonus_bag))
    assert attachment.quantity == 1

    # A slot is freed, and the player takes the attachment from the mailbox (as the client does); the bag
    # is then in the bags, and it opens.
    model = BezgelorWorld.Inventory.load(id)
    model = BezgelorWorld.Inventory.remove_count(model, @filler, 1, :quest)
    {:ok, _} = BezgelorWorld.Inventory.commit(model)

    ctx = %{character_id: id, character_name: character.name, at_mailbox?: fn _unit -> true end}

    packets =
      BezgelorWorld.Mail.take_attachment(ctx, %{
        mail_id: mail.id,
        index: attachment.index,
        mailbox_unit_id: 1
      })

    assert %{result: :ok} = List.last(packets),
           "the attachment was not taken: #{inspect(packets)}"

    assert eventually(fn -> bag_count(id) == 1 end, 5_000) ||
             flunk("the claimed bag is not in the bags")

    open_bag(id, character.name)
    leave(zone, player)
    assert script_errors(zone) == []
  end

  test "a member who finishes the run and then takes the portal to another zone is paid once, in the database",
       %{account: account, character: character} do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    probe = gold_until_probe(zone, player)

    # The session is in another instance of the mall when the last kill finishes the run.
    other =
      start_zone(
        world_id: @mall,
        instance_id: 4_304,
        scripts: [],
        instance: %{kind: :expedition, difficulty: 0, defeated: []}
      )

    session = connection()

    _ =
      enter(other, session,
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    :ok = BezgelorWorld.WorldManager.register_session(account.id, id, character.name, session)
    :ok = BezgelorWorld.WorldManager.update_session_zone(id, @mall, 4_304)
    on_exit(fn -> BezgelorWorld.WorldManager.unregister_session(account.id, session) end)

    kill(zone, player, probe)
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)

    assert eventually(fn -> cold_cash(id) == 30 end, 5_000) ||
             flunk("the live member was paid #{cold_cash(id)} ColdCash, not 30")

    assert eventually(fn -> bag_count(id) == 1 end, 5_000) ||
             flunk("the live member has #{bag_count(id)} bonus bags, not 1")

    assert eventually(fn -> omnibits(account.id) == gold_omnibits() end, 5_000) ||
             flunk("the live member has #{omnibits(account.id)} OmniBits")

    # Paid once: nothing more after two ticks in the other instance.
    Process.sleep(@two_ticks)
    assert cold_cash(id) == 30, "the live member was paid twice: #{cold_cash(id)}"
    assert bag_count(id) == 1
    assert omnibits(account.id) == gold_omnibits()
    assert script_errors(zone) == []
  end

  test "a member who leaves for another zone with full bags gets the bonus bag by mail, once, and nothing vanishes",
       %{account: account, character: character} do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    fill_bags(id)
    probe = gold_until_probe(zone, player)

    # The session is in another instance of the mall when the last kill finishes the run.
    other =
      start_zone(
        world_id: @mall,
        instance_id: 4_304,
        scripts: [],
        instance: %{kind: :expedition, difficulty: 0, defeated: []}
      )

    session = connection()

    _ =
      enter(other, session,
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    :ok = BezgelorWorld.WorldManager.register_session(account.id, id, character.name, session)
    :ok = BezgelorWorld.WorldManager.update_session_zone(id, @mall, 4_304)
    on_exit(fn -> BezgelorWorld.WorldManager.unregister_session(account.id, session) end)

    kill(zone, player, probe)
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)

    assert eventually(fn -> cold_cash(id) == 30 end, 5_000) ||
             flunk("the live member was paid #{cold_cash(id)} ColdCash, not 30")

    # The bags are full: the bonus bag is mailed to the member, and it is not in the bags.
    mail =
      eventually(
        fn ->
          Enum.find(BezgelorDb.Mail.list_all(id), fn m ->
            Enum.any?(m.attachments, &(&1.item_id == @bonus_bag))
          end)
        end,
        5_000
      ) ||
        flunk(
          "the live member's bonus bag was not mailed: #{inspect(BezgelorDb.Mail.list_all(id))}"
        )

    assert bag_count(id) == 0, "a full bag holds the bonus bag as well as the mail"

    assert Enum.count(BezgelorDb.Mail.list_all(id), fn m ->
             Enum.any?(m.attachments, &(&1.item_id == @bonus_bag))
           end) == 1

    assert eventually(fn -> omnibits(account.id) == gold_omnibits() end, 5_000) ||
             flunk("the live member has #{omnibits(account.id)} OmniBits")

    # Paid once: nothing more after two ticks in the other instance.
    Process.sleep(@two_ticks)
    assert cold_cash(id) == 30, "the live member was paid twice: #{cold_cash(id)}"
    assert bag_count(id) == 0

    assert Enum.count(BezgelorDb.Mail.list_all(id), fn m ->
             Enum.any?(m.attachments, &(&1.item_id == @bonus_bag))
           end) == 1

    assert omnibits(account.id) == gold_omnibits()
    assert script_errors(zone) == []
  end

  # The OmniBit (account currency) id of the run's reward, and what a gold run grants of it.
  @omnibits 6
  defp omnibits(account_id), do: BezgelorDb.AccountCurrencies.balance(account_id, @omnibits)

  defp gold_omnibits do
    for(
      {:account_currency, @omnibits, n, _source} <- Stations.actions(Stations.definition(), :gold),
      do: n
    )
    |> Enum.sum()
  end

  # A gold run up to the Main Event's last kill: the probe stands, and the run is still going.
  defp gold_until_probe(zone, player) do
    play_until_showroom(zone, player)

    for {goal, goal_status} <- Stations.win_bonuses(zone) do
      assert goal_status == :succeeded, "bonus #{goal} is #{inspect(goal_status)}, not won"
    end

    move(zone, player, wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)
    clear_stage(zone, player, [@turret], 5060, 4)
    clear_stage(zone, player, @bots, 5061, 2)

    eventually(fn -> alive(zone, @probe) != [] end, 8_000) ||
      flunk("the probe never stood: #{inspect(running(zone))}")

    hd(alive(zone, @probe))
  end

  test "a player who finishes the run and then loses the connection is paid the whole gold run, once",
       %{account: account, character: character} do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    probe = gold_until_probe(zone, player)

    # The last kill finishes the run; the player leaves before the tick that applies the pay. The pay is
    # owed to the members at the finish, so the character is paid by id, bag and OmniBit as well.
    kill(zone, player, probe)
    assert {:ok, _entity} = Instance.leave(zone, player)

    assert eventually(fn -> cold_cash(id) == 30 end, 5_000) ||
             flunk("the player who left was paid #{cold_cash(id)} ColdCash, not 30")

    assert eventually(fn -> bag_count(id) == 1 end, 5_000) ||
             flunk("the player who left has #{bag_count(id)} bonus bags, not 1")

    assert eventually(fn -> omnibits(account.id) == gold_omnibits() end, 5_000) ||
             flunk(
               "the player who left has #{omnibits(account.id)} OmniBits, not #{gold_omnibits()}"
             )

    # The character comes back after the pay: the run is paid once, so nothing is paid again.
    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    _ = Instance.info(zone)
    # (two ticks, for a second pay to be applied if it were there)
    Process.sleep(@two_ticks)

    assert cold_cash(id) == 30, "coming back paid ColdCash again: #{cold_cash(id)}"
    assert bag_count(id) == 1, "coming back gave a second bonus bag"
    assert omnibits(account.id) == gold_omnibits(), "coming back paid OmniBits again"

    leave(zone, player)
    assert script_errors(zone) == []
  end

  test "a gold run's OmniBit is in the account's ledger as the public event's grant, not a quest's",
       %{account: account, character: character} do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    gold_run(zone, player)

    assert eventually(fn -> omnibits(account.id) == gold_omnibits() end, 5_000) ||
             flunk(
               "the gold run granted #{omnibits(account.id)} OmniBits, not #{gold_omnibits()}"
             )

    grants =
      for t <- BezgelorDb.AccountCurrencies.transactions(account.id),
          t.currency_id == @omnibits,
          do: t

    assert [grant] = grants
    assert grant.reason == "public_event", "the ledger reason is #{inspect(grant.reason)}"
    assert grant.details["public_event_id"] == @event

    leave(zone, player)
    assert script_errors(zone) == []
  end

  # A Signature account holds the Player role, whose `account.signature` makes it Signature
  # (`BezgelorWorld.Account.Tier`); the run's ColdCash is a quarter more for it (30 gives 37).
  # A plain account: the Player role is taken away, so the account is Basic (`account.signature` is not held).
  defp make_free(account) do
    if role = BezgelorDb.Authorization.get_role_by_name("Player"),
      do: BezgelorDb.Authorization.remove_role(account, role)

    refute BezgelorDb.Authorization.has_permission?(account.id, "account.signature")
  end

  defp make_signature(account) do
    unless BezgelorDb.Authorization.has_permission?(account.id, "account.signature") do
      {:ok, _} =
        BezgelorDb.Authorization.assign_role(
          account,
          BezgelorDb.Authorization.get_role_by_name("Player")
        )
    end

    assert BezgelorWorld.Account.Tier.of(account.id) == 1
    assert BezgelorWorld.PublicEvent.Run.signature(20) == 25
    assert BezgelorWorld.PublicEvent.Run.signature(30) == 37
  end

  test "a Signature account's gold run pays a quarter more ColdCash: 30 gives 37",
       %{account: account, character: character} do
    make_signature(account)
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    gold_run(zone, player)

    assert eventually(fn -> cold_cash(id) == 37 end, 5_000) ||
             flunk("the Signature gold run paid #{cold_cash(id)} ColdCash, not 37")

    leave(zone, player)
    assert script_errors(zone) == []
  end

  test "a Signature account that finishes the run and then loses the connection is paid the same 37 as the zone pays",
       %{account: account, character: character} do
    make_signature(account)
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    probe = gold_until_probe(zone, player)
    kill(zone, player, probe)
    assert {:ok, _entity} = Instance.leave(zone, player)

    assert eventually(fn -> cold_cash(id) == 37 end, 5_000) ||
             flunk("the Signature player who left was paid #{cold_cash(id)} ColdCash, not 37")

    assert script_errors(zone) == []
  end

  # AutoMania (4526) is not finished in the definition: this test opens it for itself (`OpenStation`, restored
  # on exit). A run draws its stations afresh when a zone starts, so the zone is started again until the run
  # has AutoMania among the stations it drew.
  @automania 4526

  # The zone's run starts when a player is in it: a player enters each zone started here.
  defp zone_drawing(station, id, account_id, tries) do
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: account_id]
      )

    # (the run is read once it is running: the event starts on a tick)
    drawn =
      if eventually(fn -> running(zone) != nil end, 8_000) do
        definition = Stations.definition()

        for group <- running(zone).run.stations,
            do: BezgelorWorld.PublicEvent.Run.station_id(definition, group)
      else
        []
      end

    cond do
      station in drawn ->
        {zone, player}

      tries <= 1 ->
        flunk(
          "no run in #{tries} starts drew station #{station}: finished #{inspect(Stations.definition().run.finished)}, " <>
            "last drawn #{inspect(drawn)}"
        )

      true ->
        _ = InstanceSupervisor.stop_instance(@mall, 4_303)
        zone_drawing(station, id, account_id, tries - 1)
    end
  end

  test "an AutoMania run pays its medal in the database, and leaving does not change it",
       %{character: character} do
    original = BezgelorWorld.OpenStation.open([@automania])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)

    id = character.id
    {zone, player} = zone_drawing(@automania, id, character.account_id, 8)

    play_run(zone, player)
    {_medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the AutoMania run paid #{cold_cash(id)} in the database, not #{pay}")

    leave(zone, player)
    assert cold_cash(id) == pay, "leaving changed ColdCash to #{cold_cash(id)}"
    assert script_errors(zone) == []
  end

  test "a silver run pays 20 ColdCash, one Promotional Pack (85133), no Bonus Bag, and 1 OmniBit",
       %{character: character} do
    id = character.id
    zone = zone_ferris_only()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_ferris_only(zone, player)

    # The zone reports silver first: 500 points (the Main Event's 300, the capture's 100 and the Mall Slank's
    # 100) against thresholds 360, 480 and 540.
    assert %{tier: 2, points: 500, thresholds: [360, 480, 540]} = Stations.run_medal(zone)
    assert {:silver, 20} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == 20 end, 5_000) ||
             flunk("the silver run paid #{cold_cash(id)} ColdCash, not 20")

    assert eventually(fn -> pack_count(id) == 1 end, 5_000) ||
             flunk("the silver run left #{pack_count(id)} Promotional Packs, not 1")

    assert eventually(fn -> omnibits(character.account_id) == 1 end, 5_000) ||
             flunk("the silver run paid #{omnibits(character.account_id)} OmniBits, not 1")

    assert bag_count(id) == 0, "the silver run gave a Bonus Bag"
    leave(zone, player)
    assert script_errors(zone) == []
  end

  test "a bronze run pays 10 ColdCash, one Promotional Pack (85133), no Bonus Bag, and 1 OmniBit",
       %{character: character} do
    id = character.id
    zone = zone_ferris_and_basement()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_two_stations(zone, player)

    # The zone reports bronze first: 500 points (the Main Event's 300, the capture's 100 and the Mall Slank's
    # 100, and no bobbleheads) of a pool of 500 bonus points: thresholds 400, 600 and 700.
    assert %{tier: 1, points: 500, thresholds: [400, 600, 700]} = Stations.run_medal(zone)
    assert {:bronze, 10} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == 10 end, 5_000) ||
             flunk("the bronze run paid #{cold_cash(id)} ColdCash, not 10")

    assert eventually(fn -> pack_count(id) == 1 end, 5_000) ||
             flunk("the bronze run left #{pack_count(id)} Promotional Packs, not 1")

    assert eventually(fn -> omnibits(character.account_id) == 1 end, 5_000) ||
             flunk("the bronze run paid #{omnibits(character.account_id)} OmniBits, not 1")

    assert bag_count(id) == 0, "the bronze run gave a Bonus Bag"
    leave(zone, player)
    assert script_errors(zone) == []
  end

  test "a run that wins every bonus pays gold in the database: 30 ColdCash and the Bonus Bag (85134), no Pack",
       %{character: character} do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_run(zone, player)

    # Every bonus is won (the run's points are all of its pool), so the run is gold, not bronze.
    assert {:gold, 30} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == 30 end, 5_000) ||
             flunk("the gold run paid #{cold_cash(id)} ColdCash, not 30")

    assert eventually(fn -> bag_count(id) == 1 end, 5_000) ||
             flunk("the gold run left #{bag_count(id)} Bonus Bags, not 1")

    assert pack_count(id) == 0, "the gold run gave a Promotional Pack"
    leave(zone, player)
    assert script_errors(zone) == []
  end

  @pack 85_133
  defp pack_count(id), do: Enum.count(bags(id), &(&1.item_id == @pack))

  # The zone is stopped and started again as a server restart does: its run, its objectives and its
  # stations are the zone's own memory, and the instance comes back with nothing running.
  defp restart(_zone) do
    _ = InstanceSupervisor.stop_instance(@mall, 4_303)
    zone()
  end

  # A connection the test can kill: the zone monitors it, so its death is the :DOWN of a dropped socket (not a
  # logout), and the player leaves the zone the way the zone's own handler removes it.
  defp killable_connection, do: spawn(fn -> Process.sleep(:infinity) end)

  defp drop_connection(zone, conn) do
    before = Instance.player_count(zone)
    Process.exit(conn, :kill)

    assert eventually(fn -> Instance.player_count(zone) == before - 1 end, 5_000) ||
             flunk(
               "the dropped connection left #{Instance.player_count(zone)} players, not #{before - 1}"
             )
  end

  # Like `play_until_showroom/2`, with `others` gathered beside the player at every station (they are members).
  defp play_until_showroom_with(zone, player, others) do
    move(zone, player, wl(@entry))
    for o <- others, do: move(zone, o, wl(@entry))
    await_status(zone, @greeter, :active)

    move(zone, player, wl(@greeter_marker))
    for o <- others, do: move(zone, o, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    Stations.play_drawn(zone, player, others)
    await_status(zone, @showroom_gather, :active)
  end

  defp omnibits_of(medal) do
    for(
      {:account_currency, @omnibits, n, _source} <- Stations.actions(Stations.definition(), medal),
      do: n
    )
    |> Enum.sum()
  end

  test "a member whose connection dies before the last kill is not paid by that kill; the partner is paid once, and no error is logged",
       %{character: character} do
    {_acc, char_b} = account_with_character(%{})
    zone = zone()

    a =
      enter(zone, connection(),
        id: character.id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    dead = killable_connection()

    b =
      enter(zone, dead,
        id: char_b.id,
        position: wl(@entry),
        character: [level: 20, account_id: char_b.account_id]
      )

    play_until_showroom_with(zone, a, [b])
    assert running(zone).members == 2, "the run counts #{running(zone).members} members, not 2"

    drop_connection(zone, dead)

    assert running(zone).members == 1,
           "the dropped member is still a member of the run: #{running(zone).members} members"

    log = capture_log(fn -> play_main_event(zone, a) end)

    {_medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(character.id) == pay end, 5_000) ||
             flunk("the partner was paid #{cold_cash(character.id)} ColdCash, not #{pay}")

    Process.sleep(@two_ticks)

    assert cold_cash(character.id) == pay,
           "the partner was paid twice: #{cold_cash(character.id)}"

    assert cold_cash(char_b.id) == 0, "the member who dropped was paid #{cold_cash(char_b.id)}"
    refute log =~ "[error]", "the run logged an error: #{log}"
    assert script_errors(zone) == []
  end

  test "a player whose connection dies before the last kill finds the run again, and is paid once when they finish it",
       %{character: character} do
    zone = zone()
    dead = killable_connection()

    first =
      enter(zone, dead,
        id: character.id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_until_showroom(zone, first)
    drop_connection(zone, dead)

    assert running(zone) != nil, "the run ended with its only player's connection"

    again =
      enter(zone, connection(),
        id: character.id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_main_event(zone, again)

    {_medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(character.id) == pay end, 5_000) ||
             flunk(
               "the player came back and was paid #{cold_cash(character.id)} ColdCash, not #{pay}"
             )

    Process.sleep(@two_ticks)
    assert cold_cash(character.id) == pay, "paid twice: #{cold_cash(character.id)}"
    assert script_errors(zone) == []
  end

  test "a run finished and then its connection dropped: ColdCash, OmniBits and the medal's item are in the database, once",
       %{character: character} do
    id = character.id
    zone = zone()
    dead = killable_connection()

    player =
      enter(zone, dead,
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_run(zone, player)
    {medal, pay} = Stations.medal_pay(zone)

    drop_connection(zone, dead)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the dropped member has #{cold_cash(id)} ColdCash, not #{pay}")

    assert eventually(fn -> omnibits(character.account_id) == omnibits_of(medal) end, 5_000) ||
             flunk("the dropped member has #{omnibits(character.account_id)} OmniBits")

    case medal do
      :gold ->
        assert eventually(fn -> bag_count(id) == 1 end, 5_000), "no Bonus Bag for gold"

      _ ->
        assert eventually(fn -> pack_count(id) == 1 end, 5_000),
               "no Promotional Pack for #{medal}"
    end

    Process.sleep(@two_ticks)
    assert cold_cash(id) == pay, "paid twice: #{cold_cash(id)}"
    assert omnibits(character.account_id) == omnibits_of(medal), "OmniBits paid twice"
    assert script_errors(zone) == []
  end

  # The reward's pack is mailed when the bags are full (`ItemRewards`). A mail carries ten attachments, one
  # per stack, so a count of more than ten stacks is the smallest way the mail step fails: it is refused
  # with :too_many_attachments, and the log names the character, the item and the count.
  test "a full bag whose mail fails logs the character, the item and the count", %{
    character: character
  } do
    id = character.id
    fill_bags(id)

    {:ok, item} = BezgelorData.Store.get(:items, @pack)
    max = max(item.max_stack_count || 1, 1)
    count = 11 * max + 1

    log =
      capture_log(fn ->
        _ = BezgelorWorld.Quest.ItemRewards.handle(:item, id, @pack, count)
      end)

    assert log =~ "[warning]", "no warning logged: #{log}"
    assert log =~ "for character #{id}", "the log does not name the character: #{log}"

    assert log =~ "reward item #{@pack} x#{count}",
           "the log does not name the item and count: #{log}"

    assert log =~ "too_many_attachments", "the mail failed for another reason: #{log}"
    assert pack_count(id) == 0
  end

  test "a full bag whose reward is mailed: the pack arrives in the mailbox once", %{
    character: character
  } do
    id = character.id
    fill_bags(id)

    _ = BezgelorWorld.Quest.ItemRewards.handle(:item, id, @pack, 1)

    packs =
      for mail <- BezgelorDb.Mail.list_all(id),
          attachment <- mail.attachments,
          attachment.item_id == @pack,
          do: attachment.quantity

    assert packs == [1], "the mailbox holds the pack #{inspect(packs)} times, not once"
  end

  test "a lost connection leaves the run in place: re-entering finds the first station played", %{
    character: character
  } do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    [first_played] = play_stations(zone, player, 1)
    assert status(zone, first_played) == :succeeded

    disconnect(zone, player)

    _ =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    assert running(zone) != nil, "the run ended with its only player's connection"
    assert status(zone, first_played) == :succeeded, "the run lost the station it played"
    assert cold_cash(id) == 0
    assert script_errors(zone) == []
  end

  test "a player lying dead at the last kill is paid once, with the partner who finished the run",
       %{character: character} do
    {acc_b, char_b} = account_with_character(%{})
    make_free(acc_b)
    zone = zone()

    a =
      enter(zone, connection(),
        id: character.id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    b =
      enter(zone, connection(),
        id: char_b.id,
        position: wl(@entry),
        character: [level: 20, account_id: char_b.account_id]
      )

    play_until_showroom_with(zone, a, [b])

    # Both players stand at the showroom for its gather (the stations leave B at the last station, which the
    # gather counts as absent: the gather would wait out its 60 s patience). B dies during the Main Event,
    # before its last kill, and stays in the zone (lying dead, not dropped).
    move(zone, b, wl(@showroom))
    play_main_event(zone, a, fn -> damage(zone, b, b, 10_000_000) end)
    {_medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(char_b.id) == pay end, 5_000) ||
             flunk("the dead member was paid #{cold_cash(char_b.id)} ColdCash, not #{pay}")

    Process.sleep(@two_ticks)
    assert cold_cash(char_b.id) == pay, "the dead member was paid twice: #{cold_cash(char_b.id)}"
    assert cold_cash(character.id) == pay
    assert script_errors(zone) == []
  end

  test "a member who reconnects while the old connection is still in the zone is paid once",
       %{character: character} do
    id = character.id
    zone = zone()

    old =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_until_showroom(zone, old)
    seed = running(zone).run.seed

    # The same character enters again on a new connection: the zone drops the old one (`:reenter`). The client
    # is in the same instance, so the run stays: a re-entry must not reset it (the map script's stop `:reset`).
    again =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    case running(zone) do
      nil ->
        flunk("the re-entry reset the run: the event stopped")

      e ->
        assert e.run.seed == seed,
               "the re-entry reset the run: its seed changed from #{seed} to #{e.run.seed}"
    end

    play_main_event(zone, again)
    {_medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the reconnected member was paid #{cold_cash(id)} ColdCash, not #{pay}")

    Process.sleep(@two_ticks)
    assert cold_cash(id) == pay, "the reconnected member was paid twice: #{cold_cash(id)}"
    assert script_errors(zone) == []
  end

  # The other connection is a second client that has changed worlds on its way here, so the unit it brings has
  # the character's other id (`BezgelorCore.EntityId.next_player/1`): still one unit of the character, one pay.
  test "a character who enters on a second connection under the other unit id is paid once",
       %{character: character} do
    id = character.id
    zone = zone()

    old =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_until_showroom(zone, old)
    seed = running(zone).run.seed

    # The zone drops the unit of the first connection. The client
    # is in the same instance, so the run stays: a re-entry must not reset it (the map script's stop `:reset`).
    other = change_unit_id(id)

    again =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    case running(zone) do
      nil ->
        flunk("the re-entry reset the run: the event stopped")

      e ->
        assert e.run.seed == seed,
               "the re-entry reset the run: its seed changed from #{seed} to #{e.run.seed}"
    end

    assert again == other
    assert Instance.get_entity(zone, old) == :error
    play_main_event(zone, again)
    {_medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the reconnected member was paid #{cold_cash(id)} ColdCash, not #{pay}")

    Process.sleep(@two_ticks)
    assert cold_cash(id) == pay, "the reconnected member was paid twice: #{cold_cash(id)}"
    assert script_errors(zone) == []
  end

  test "a member who walks out at the showroom resets the run, and the next arrival starts a fresh one",
       %{character: character} do
    id = character.id
    zone = zone()

    a =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_until_showroom(zone, a)

    # A real leave (the portal, not a reload or a re-entry): the last player out stops the run (`:reset`).
    leave(zone, a)

    enter(zone, connection(),
      id: id,
      position: wl(@entry),
      character: [level: 20, account_id: character.account_id]
    )

    # A fresh run: its greeter is open and its showroom gather has not come yet.
    assert eventually(fn -> status(zone, @greeter) == :active end, 5_000) ||
             flunk("the next arrival did not start a fresh run: #{inspect(running(zone))}")

    assert status(zone, @showroom_gather) == :inactive
  end

  test "a restart between the end of a run and the next login keeps ColdCash and pays nothing twice",
       %{character: character} do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    play_run(zone, player)
    {_medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the run paid #{cold_cash(id)}, not #{pay}, before the restart")

    zone = restart(zone)
    assert cold_cash(id) == pay, "the restart changed ColdCash to #{cold_cash(id)}"

    # The next login: nothing is running, and nothing pays for the finished run.
    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    await_status(zone, @greeter, :active)
    assert status(zone, @showroom_gather) != :succeeded, "the finished run is still running"
    assert cold_cash(id) == pay, "the next login paid #{cold_cash(id)}, not #{pay}"
    leave(zone, player)
    assert cold_cash(id) == pay
    assert script_errors(zone) == []
  end

  test "a restart in the middle of a run pays nothing for it, and the next run is a fresh one",
       %{character: character} do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    [first_played] = play_stations(zone, player, 1)
    assert cold_cash(id) == 0

    zone = restart(zone)
    assert cold_cash(id) == 0, "a restart mid-run paid #{cold_cash(id)}"

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    await_status(zone, @greeter, :active)

    assert status(zone, first_played) != :succeeded,
           "the interrupted run's station carried over"

    play_run(zone, player)
    {_medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the full run after the restart paid #{cold_cash(id)}, not #{pay}")

    leave(zone, player)
    assert cold_cash(id) == pay
    assert script_errors(zone) == []
  end

  test "leaving after the first station pays nothing, and re-entering starts a fresh run", %{
    character: character
  } do
    id = character.id
    zone = zone()

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    [first_played] = play_stations(zone, player, 1)
    assert cold_cash(id) == 0

    leave(zone, player)
    assert cold_cash(id) == 0, "leaving after a station paid #{cold_cash(id)}"

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        character: [level: 20, account_id: character.account_id]
      )

    await_status(zone, @greeter, :active)
    assert status(zone, first_played) != :succeeded, "the left run's station carried over"

    play_run(zone, player)
    {_medal, pay} = Stations.medal_pay(zone)

    assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
             flunk("the fresh run paid #{cold_cash(id)}, not #{pay}")

    leave(zone, player)
    assert cold_cash(id) == pay
    assert script_errors(zone) == []
  end
end
