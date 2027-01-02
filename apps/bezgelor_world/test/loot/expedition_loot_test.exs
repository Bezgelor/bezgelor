defmodule BezgelorWorld.Loot.ExpeditionLootTest do
  @moduledoc """
  A finished veteran expedition gives each member one of its own items (`BezgelorData.ExpeditionLoot`), at item level
  65, in the bags or by mail. The zone's own functions finish the client's events; the reward they ask for is then
  carried out for a character of the database.
  """
  use BezgelorDb.DataCase, async: false

  # (the zone here has no creatures, so the events' own spawns complain)
  @moduletag :capture_log

  import BezgelorWorld.MailFixtures, only: [player: 1, bag_items: 1]

  alias BezgelorCore.Entity
  alias BezgelorData.{ExpeditionLoot, PublicEvents, ScaledItems}
  alias BezgelorProtocol.Packets.World.ServerItemAdd
  alias BezgelorWorld.Loot.PrimeCopy
  alias BezgelorWorld.PublicEvent.Rewards
  alias BezgelorWorld.Quest.{ContentSteps, ItemRewards}
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests}
  alias BezgelorWorld.Zone.PublicEvents, as: ZoneEvents

  @guid 0x2000_0001
  @other 0x2000_0002

  @warrior 1
  @esper 3
  @stalker 5

  # {event, world}: Fragment Zero, the first and the last of Rage Logic's two.
  @fragment_zero {680, 3180}
  @rage_logic_first {213, 1627}
  @rage_logic {214, 1627}
  # The event of the holiday expedition Quiet Downs.
  @quiet_downs 597
  @expeditions [
    @fragment_zero,
    {108, 1319},
    {95, 1232},
    {781, 3404},
    @rage_logic,
    {390, 2149},
    {447, 2188},
    {446, 2183}
  ]

  # Pest Control Scalpels, Fragment Zero's claws.
  @scalpels 91_695

  setup do
    # The finishers are no characters of the database: no history of their runs.
    Application.put_env(:bezgelor_world, :public_event_history, false)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :public_event_history) end)
  end

  defp veteran(prime_level \\ 0),
    do: %{kind: :expedition, difficulty: 1, prime_level: prime_level}

  defp normal, do: %{kind: :expedition, difficulty: 0, prime_level: 0}

  defp zone(world_id, instance, classes) do
    %{
      zone_id: world_id,
      instance_id: 1,
      zone_data: %{instance: instance},
      spatial_grid: nil,
      zone_creatures: Creatures.new(world_id),
      player_challenges: %{},
      player_info:
        Map.new(classes, fn {guid, class} ->
          {guid,
           %{
             character_id: nil,
             connection: self(),
             character: %{id: guid, class: class, faction_id: 166}
           }}
        end),
      entities:
        Map.new(classes, fn {guid, _} ->
          {guid,
           %Entity{
             guid: guid,
             type: :player,
             name: "Finisher",
             level: 50,
             position: {0.0, 0.0, 0.0}
           }}
        end)
    }
  end

  # Finishes the event for players `{guid, class}`, with `goals` ([{objective, amount}]) done first: the actions each
  # is rewarded with.
  defp finish({event, world_id}, instance, classes, goals \\ []) do
    assert %{world_id: ^world_id} = PublicEvents.template(event)
    me = self()

    effect = fn state, effect ->
      send(me, {:effect, effect})
      state
    end

    {state, :ok} =
      ZoneEvents.start(
        ZoneEvents.zone_loaded(zone(world_id, instance, classes)),
        event,
        :script,
        effect
      )

    state =
      Enum.reduce(goals, state, fn {objective, amount}, state ->
        state |> ZoneEvents.advance(event, objective, amount, effect) |> elem(0)
      end)

    ZoneEvents.stop(state, event, :success, effect)
    for {:reward, guid, actions} <- effects([]), into: %{}, do: {guid, actions}
  end

  defp effects(got) do
    receive do
      {:effect, effect} -> effects([effect | got])
    after
      0 -> Enum.reverse(got)
    end
  end

  defp own(actions), do: for({:event_item, id, 1, attrs} <- actions, do: {id, attrs})

  defp supplies(actions),
    do: for({:item, id, 1} <- actions, id in [55_396, 55_397, 55_398], do: id)

  defp gear(actions),
    do:
      for(
        {:event_item, id, 1} <- actions,
        %{} = gear <- [BezgelorData.Loot.gear_item(id)],
        do: gear.id
      )

  describe "the item level" do
    test "is the base level, with the item's own quality and no Prime tier" do
      assert PrimeCopy.attrs(@scalpels, 65, fn -> 0.9 end) ==
               {:ok, %{item_level: 65, item_quality: 4, prime_tier: 0}}
    end

    test "is the same for a purple copy: a quarter of them, and never an orange one" do
      qualities =
        for step <- 0..99 do
          {:ok, copy} = PrimeCopy.attrs(@scalpels, 65, fn -> step / 100 end)
          assert %{item_level: 65, prime_tier: 0} = copy
          copy.item_quality
        end

      assert Enum.frequencies(qualities) == %{4 => 75, 5 => 25}
    end

    test "is refused for an item of a fixed level and one the client does not have" do
      assert {:error, :not_scalable} = PrimeCopy.attrs(81_359, 65, fn -> 0.0 end)
      assert {:error, :not_scalable} = PrimeCopy.attrs(999_999_999, 65, fn -> 0.0 end)
    end
  end

  describe "a finished veteran expedition" do
    test "gives one of its own items at level 65, and nothing of the open world's" do
      for {_event, world} = expedition <- @expeditions, class <- [@warrior, @esper] do
        %{@guid => actions} = finish(expedition, veteran(), [{@guid, class}])

        assert [{id, %{item_level: 65, item_quality: quality, prime_tier: 0}}] = own(actions),
               "world #{world}"

        assert quality in [4, 5]
        assert id in Enum.map(ExpeditionLoot.items_for(world, class), & &1.id)
        assert gear(actions) == []
        # The rest stays: experience, money and the supplies.
        assert [{:xp, _, _}, {:currency, 1, _} | _] = actions
        assert [_] = supplies(actions)
      end
    end

    test "gives the same level at every Prime level, for now" do
      for prime <- 0..15 do
        %{@guid => actions} = finish(@fragment_zero, veteran(prime), [{@guid, @stalker}])
        assert [{_, %{item_level: 65, prime_tier: 0}}] = own(actions), "Prime #{prime}"
        assert gear(actions) == []
      end
    end

    test "gives it for each medal" do
      looter = {@stalker, 166}
      item = &Rewards.expedition_item(:expedition, &1, 3180, veteran(), looter, fn -> 0.0 end)
      assert [{:item, id, 1, attrs}] = item.(1)
      assert item.(2) == [{:item, id, 1, attrs}]
      assert item.(3) == [{:item, id, 1, attrs}]
      assert item.(0) == []

      # Finished events, whose supplies show the medal: Outpost M-13 with bronze, Fragment Zero with silver, and with
      # gold once its bonus goal is done (4686, the 250 Skeech that veteran asks for in place of 20).
      for {expedition, goals, supplies} <- [
            {{108, 1319}, [], 55_396},
            {@fragment_zero, [], 55_397},
            {@fragment_zero, [{4686, 250}], 55_398}
          ] do
        %{@guid => actions} = finish(expedition, veteran(), [{@guid, @stalker}], goals)
        assert [{_, %{item_level: 65}}] = own(actions)
        assert supplies(actions) == [supplies]
      end
    end

    test "gives each member an item of their class" do
      for _ <- 1..20 do
        rewards = finish(@fragment_zero, veteran(), [{@guid, @warrior}, {@other, @stalker}])

        for {guid, class} <- [{@guid, @warrior}, {@other, @stalker}] do
          assert [{id, _}] = own(rewards[guid])
          assert id in Enum.map(ExpeditionLoot.items_for(3180, class), & &1.id)
        end
      end
    end

    test "can give every item of the class's list" do
      ids = Enum.map(ExpeditionLoot.items_for(3180, @stalker), & &1.id)
      steps = length(ids)

      got =
        for n <- 0..(steps - 1) do
          rand = fn -> (n + 0.5) / steps end

          [{:item, id, 1, _}] =
            Rewards.expedition_item(:expedition, 1, 3180, veteran(), @stalker, rand)

          id
        end

      assert got == ids
      # The highest number a draw can give is still an item.
      assert [{:item, _, 1, _}] =
               Rewards.expedition_item(:expedition, 1, 3180, veteran(), @stalker, fn ->
                 0.9999999999999999
               end)
    end
  end

  test "everything else keeps the open world's gear" do
    for {name, content, instance} <- [
          {"normal difficulty", @fragment_zero, normal()},
          {"no instance", @fragment_zero, nil},
          {"the first half of Rage Logic", @rage_logic_first, veteran()}
        ] do
      %{@guid => actions} = finish(content, instance, [{@guid, @stalker}])
      assert own(actions) == [], name
    end

    # Its gold medal always gives one.
    %{@guid => actions} = finish(@fragment_zero, normal(), [{@guid, @stalker}], [{4416, 20}])
    assert [_] = gear(actions)

    holiday = ContentSteps.content_kind(@quiet_downs, veteran())
    assert Rewards.expedition_item(holiday, 3, 3180, veteran(), @stalker, fn -> 0.0 end) == []

    # A veteran dungeon, and an expedition with no list.
    for {kind, world} <- [{:dungeon, 382}, {:expedition, 999_999}],
        do:
          assert(
            Rewards.expedition_item(kind, 3, world, veteran(), @stalker, fn -> 0.0 end) == []
          )

    # Nobody's class known: no item that may not fit.
    assert Rewards.expedition_item(:expedition, 3, 3180, veteran(), nil, fn -> 0.0 end) == []
  end

  describe "the player gets it" do
    setup do
      %{@guid => actions} = finish(@fragment_zero, veteran(), [{@guid, @stalker}])
      [{id, _}] = own(actions)
      # A copy of the full Prime system: each field differs from the item's own.
      attrs = %{item_level: 85, item_quality: 5, prime_tier: 4}
      {:ok, p: player("Prime"), id: id, attrs: attrs}
    end

    defp reward(p, id, attrs) do
      info = %{character: %{id: p.character.id, level: 50, class: @stalker}, guid: @guid}
      PlayerQuests.reward(info, [{:event_item, id, 1, attrs}])
    end

    test "in the bags", %{p: p, id: id, attrs: attrs} do
      reward(p, id, attrs)

      assert [row] = bag_items(p)
      assert row.item_id == id

      assert Map.take(row, ScaledItems.fields()) == %{
               item_level: 85,
               item_quality: 5,
               prime_tier: 4
             }
    end

    test "and the client is told its level, quality and tier", %{p: p, id: id, attrs: attrs} do
      packed = 85 + 5 * 65_536 + 4 * 16_777_216

      assert [%ServerItemAdd{effective_item_level: ^packed}] =
               ItemRewards.handle(:item, p.character.id, id, 1, attrs)
    end

    test "by mail when the bags are full", %{p: p, id: id, attrs: attrs} do
      for _ <- 1..16,
          do: {:ok, _} = BezgelorDb.Inventory.add_item(p.character.id, 1, 1, %{max_stack: 1})

      reward(p, id, attrs)

      refute Enum.any?(bag_items(p), &(&1.item_id == id))
      assert [%{attachments: [att]}] = BezgelorDb.Mail.list_inbox(p.character.id)
      assert att.item_id == id

      assert Map.take(att, ScaledItems.fields()) == %{
               item_level: 85,
               item_quality: 5,
               prime_tier: 4
             }
    end
  end
end
