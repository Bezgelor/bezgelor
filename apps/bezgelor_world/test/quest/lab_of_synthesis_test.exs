defmodule BezgelorWorld.Quest.LabOfSynthesisTest do
  @moduledoc """
  "Synthesis" (Exile 8996, Exo-Lab Z42) and "Containing the Destruction" (Dominion 9005, Exo-Lab Y23), played
  from the way in to the finished product in a real zone instance of Grimvault (world 1061).

  "Have Lucy step on the Synthesizer" and "Retrieve the Synthesized Cure" named units with nothing to press, so
  neither could be done. They now count on the Progress Panel, whose "Contacting Lucy" spell the client offers for
  exactly these steps, and by walking there (designed, docs/design/designed-values.md, Quests).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 180_000

  @world 1061

  # The number pads in order: the first green, the second red, then green, red and the last of either colour.
  @labs [
    %{
      quest: 8996,
      faction: 167,
      room: {1707.0, -1252.9, -4814.0},
      panel: 52_832,
      green: 52_836,
      red: 53_001,
      plate: {53_000, {2008.68, -1250.4, -4824.178}},
      product: {53_203, {1995.132, -1252.1, -4802.6}},
      pads: [56_511, 56_512, 56_513, 56_514, 56_515],
      steps: [plate: 16_374, read: 16_373, product: 16_371],
      # Two panels and two Catalyzers where they stood before, on the surface, and the step each counted for.
      before: [
        {16_373, 52_832, {1869.1, -963.9, -4879.4}},
        {16_373, 52_832, {1872.0, -963.9, -4875.8}},
        {16_372, 52_836, {1870.6, -963.9, -4881.5}},
        {16_372, 53_001, {1869.4, -963.9, -4880.3}}
      ],
      # "Contamination": the person to check on, by the marker of their room.
      check_on: {8997, 53_201, {1818.9, -1240.3, -5119.3}}
    },
    %{
      quest: 9005,
      faction: 166,
      room: {1706.0, -1254.2, -5462.0},
      panel: 54_338,
      green: 54_339,
      red: 54_340,
      plate: {54_341, {2008.777, -1251.66, -5471.752}},
      # The floor of the pod; the marker is 1.2 m above it.
      product: {54_345, {1994.957, -1253.41, -5450.07}},
      pads: [60_671, 60_673, 60_670, 60_672, 60_669],
      steps: [plate: 16_556, read: 16_557, product: 16_559],
      before: [
        {16_557, 54_338, {1711.6, -966.5, -5339.5}},
        {16_557, 54_338, {1714.6, -966.5, -5336.5}},
        {16_558, 54_339, {1713.5, -966.5, -5336.7}},
        {16_558, 54_340, {1712.0, -966.5, -5341.0}}
      ],
      # "Viral Antibodies"
      check_on: {9006, 54_405, {1817.7, -1240.1, -5800.2}}
    }
  ]

  setup do
    zone = start_zone(world_id: @world, instance_id: 899_000 + System.unique_integer([:positive]))
    {:ok, zone: zone}
  end

  for lab <- @labs do
    @lab lab

    test "#{lab.quest} can be finished from the Progress Panels", %{zone: zone} do
      lab = @lab
      {id, player} = enter_lab(zone, lab, [1, 0, 0, 0, 0, 0], lab.room)

      # Contact, then the one contacted steps on the plate: one press each.
      press(zone, player, unit(zone, player, lab, lab.panel))
      assert_progress(id, lab, [1, 1, 0, 0, 0, 0])
      press(zone, player, unit(zone, player, lab, lab.panel))
      assert_progress(id, lab, [1, 1, 1, 0, 0, 0])

      # The same panel all along: the capture has one in each lab.
      read_and_mix(zone, id, player, lab, 1)
    end

    test "#{lab.quest}, half done where the panels stood before: those inside are unused, and the rest is done there",
         %{zone: zone} do
      lab = @lab
      now = System.system_time(:millisecond)

      used =
        for {objective, creature, at} <- lab.before do
          {key, _period} = Creatures.unit_ref(%{spawn_position: at}, creature)
          {objective, key, now}
        end

      {id, player} = enter_lab(zone, lab, [1, 1, 1, 2, 2, 0], lab.room, used)

      for creature <- [lab.panel, lab.green, lab.red] do
        inside = for c <- creatures_of(zone, creature, lab.room, 15.0), do: c.entity.guid
        assert length(inside) >= 2
        hidden = Instance.hidden_units(zone, player)
        assert Enum.filter(inside, &(&1 in hidden)) == []
      end

      read_and_mix(zone, id, player, lab, 3)
    end

    test "#{lab.quest}, the quest after it: whoever is to be checked on is there and counts", %{
      zone: zone
    } do
      {quest, creature, at} = @lab.check_on
      {id, player} = enter_lab(zone, %{@lab | quest: quest}, [1, 0, 0, 0], at)
      assert [%{entity: %{guid: person}} | _] = creatures_of(zone, creature, at, 3.0)
      refute person in Instance.hidden_units(zone, player)
      Instance.entity_interact(zone, player, person)
      assert_progress(id, %{@lab | quest: quest}, [1, 1, 0, 0])
    end

    test "#{lab.quest}: stepping on the plate and coming to the product count, each only while asked for",
         %{zone: zone} do
      lab = @lab
      {_, plate} = lab.plate
      {product, product_at} = lab.product

      {id, player} = enter_lab(zone, lab, [1, 0, 0, 0, 0, 0], lab.room)
      walk(zone, player, plate)
      walk(zone, player, product_at)
      assert progress(id, lab) == [1, 0, 0, 0, 0, 0]

      {id, player} = enter_lab(zone, lab, [1, 1, 0, 0, 0, 0], lab.room)
      walk(zone, player, product_at)
      assert progress(id, lab) == [1, 1, 0, 0, 0, 0]
      walk(zone, player, plate)
      assert_progress(id, lab, [1, 1, 1, 0, 0, 0])

      {id, player} = enter_lab(zone, lab, [1, 1, 1, 4, 5, 0], lab.room)
      walk(zone, player, plate)
      assert progress(id, lab) == [1, 1, 1, 4, 5, 0]
      walk(zone, player, product_at)
      assert_progress(id, lab, [1, 1, 1, 4, 5, 1])

      assert [%{entity: %{guid: taken}}] = creatures_of(zone, product, product_at, 5.0)
      assert eventually(fn -> taken in Instance.hidden_units(zone, player) end, 3_000)
    end

    test "#{lab.quest}: a reading waits for the reagent of the one before", %{zone: zone} do
      lab = @lab
      {id, player} = enter_lab(zone, lab, [1, 1, 1, 1, 0, 0], lab.room)

      # Read ahead, the Catalyzers would offer only the pad no number solves.
      ahead = unit(zone, player, lab, lab.panel)
      press(zone, player, ahead)
      Process.sleep(3_500)
      assert progress(id, lab) == [1, 1, 1, 1, 0, 0]
      refute ahead in Instance.hidden_units(zone, player)

      assert hd(lab.pads) == solve(zone, player, unit(zone, player, lab, lab.green))
      assert_progress(id, lab, [1, 1, 1, 1, 1, 0])
      press(zone, player, ahead)
      assert_progress(id, lab, [1, 1, 1, 2, 1, 0])
    end
  end

  test "the units of one lab do nothing for the quest of the other" do
    [exile, dominion] = @labs

    for {lab, other} <- [{exile, dominion}, {dominion, exile}] do
      for {step, objective_id} <- lab.steps do
        {:ok, objective} = Store.get(:quest_objectives, objective_id)

        assert ObjectiveRules.matches?(objective, {:activate, lab.panel}, []),
               "#{lab.quest} #{step}"

        refute ObjectiveRules.matches?(objective, {:activate, other.panel}, []),
               "#{lab.quest} #{step}"
      end

      {plate, _} = lab.plate
      {product, _} = lab.product
      assert ObjectiveRules.stand_in_step(plate) == {lab.quest, 2}
      assert ObjectiveRules.stand_in_step(product) == {lab.quest, 5}
      assert ObjectiveRules.stand_in_pickup?(product)
      refute ObjectiveRules.stand_in_pickup?(plate)
    end
  end

  test "only the readings wait for a later step" do
    log = fn quest, progress ->
      %QuestLog{
        quests: %{quest => %{id: quest, state: 1, flags: 2, objectives: progress, reset: nil}}
      }
    end

    for %{quest: quest} <- @labs do
      assert QuestLog.objective_active?(log.(quest, [1, 1, 1, 0, 0, 0]), quest, 3)
      refute QuestLog.objective_active?(log.(quest, [1, 1, 1, 1, 0, 0]), quest, 3)
      assert QuestLog.objective_active?(log.(quest, [1, 1, 1, 1, 0, 0]), quest, 4)
      assert QuestLog.objective_active?(log.(quest, [1, 1, 1, 3, 4, 0]), quest, 3)
      refute QuestLog.objective_active?(log.(quest, [1, 1, 0, 0, 0, 0]), quest, 3)
    end
  end

  # -- helpers ------------------------------------------------------------------------------

  # The readings from the `first` on, each with its number pad, and then the product.
  defp read_and_mix(zone, id, player, lab, first) do
    colours = [lab.green, lab.red, lab.green, lab.red, lab.green]

    for {{colour, pad}, n} <- colours |> Enum.zip(lab.pads) |> Enum.with_index(1), n >= first do
      if n < 5 do
        press(zone, player, unit(zone, player, lab, lab.panel))
        assert_progress(id, lab, [1, 1, 1, n, n - 1, 0])
      end

      assert pad == solve(zone, player, unit(zone, player, lab, colour))
      assert_progress(id, lab, [1, 1, 1, min(n, 4), n, 0])
    end

    press(zone, player, unit(zone, player, lab, lab.panel))
    assert_progress(id, lab, [1, 1, 1, 4, 5, 1])
    assert get_in(MemoryStore.dump(id), [:quests, lab.quest, :state]) == 2
  end

  defp enter_lab(zone, lab, progress, at, used \\ []) do
    id = 64_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: lab.quest,
      state: 1,
      flags: 2,
      objectives: progress,
      reset: nil,
      used_units: used
    })

    player =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [faction_id: lab.faction, class: 1, level: 50],
        health: 10_000_000
      )

    {id, player}
  end

  # A unit of `creature` in the room that the player still sees.
  defp unit(zone, player, lab, creature) do
    hidden = Instance.hidden_units(zone, player)

    zone
    |> creatures_of(creature, lab.room, 15.0)
    |> Enum.map(& &1.entity.guid)
    |> Enum.sort()
    |> Enum.find(&(&1 not in hidden))
  end

  defp press(zone, player, unit) do
    assert is_integer(unit), "no unit left to use"
    # Past the global cooldown of the press before.
    collect_packets_for(1_600)
    %{entity: %{position: at}} = Instance.get_creature(zone, unit)
    walk(zone, player, at)
    Instance.activate_unit(zone, player, unit, :cast, System.unique_integer([:positive]))
  end

  # A press of a Catalyzer and the right number: the spell whose pad opened.
  defp solve(zone, player, unit) do
    press(zone, player, unit)
    {cast_id, spell4_id} = pad_opened()
    Instance.client_side_interaction(zone, player, cast_id, 3)
    Instance.client_side_interaction(zone, player, cast_id, 1)
    spell4_id
  end

  @pads Enum.flat_map(@labs, & &1.pads) ++ [56_546, 57_436]

  defp pad_opened do
    {_, spell4_id} = start = cast_of(await_packet(:server_spell_start, 5_000))
    if spell4_id in @pads, do: start, else: pad_opened()
  end

  defp walk(zone, player, to) do
    Instance.player_moved(zone, player, to, nil)
    Instance.info(zone)
  end

  defp assert_progress(id, lab, expected) do
    assert eventually(fn -> progress(id, lab) == expected end, 6_000),
           "#{lab.quest}: #{inspect(progress(id, lab))}, not #{inspect(expected)}"
  end

  defp progress(id, lab), do: get_in(MemoryStore.dump(id), [:quests, lab.quest, :objectives])

  defp cast_of(start) do
    r = PacketReader.new(start)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
    {cast_id, spell4_id}
  end
end
