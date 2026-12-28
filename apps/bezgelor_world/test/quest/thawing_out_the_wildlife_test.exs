defmodule BezgelorWorld.Quest.ThawingOutTheWildlifeTest do
  @moduledoc """
  "Thawing Out the Wildlife" (Quest2 5061, Whitevale; GitHub #1236): "Use the Aurin Frost Melter to thaw
  frozen animals" (QuestObjective 7231, ActivateEntity with no `data`, TargetGroup 4127 = Warm-Weather
  Jabbit 19950, Pumera 19968, Girrok 19969 and Razortail 19970, count 7). Nothing gave the player the
  melter: Spell4 28356 "Aurin Frost Melter Q5061 Q5062 - ..." (tooltip "Aurin magic that melts the ice in
  mere seconds.", a 4 s cast, 10 m, one RavelSignal) is granted by no table, and its Spell4Base cast group
  (TargetGroup 2023) is the same four creatures. `tools/quest_zone_abilities.py`'s seventh rule makes it the
  objective's ability. The same rule links "Shock the Plumclaw Prowlers" (A Shocking Solution 5924,
  QuestObjective 8920) to Spell4 31756 "Q5924 - Shock Collar".

  The client then refused the melter ("Prerequisites not met"): its target must be under Spell4 28262 "Deep Freeze"
  (Prerequisite 7900), and the animals stood without it. A recording of the live game
  (https://www.youtube.com/watch?v=t2PDOLE3u0E&t=1130) shows each in a block of ice, and what a thawed one does: seven
  thaws, three animals dead of it, two that attack and two that run.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise
  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2]

  alias BezgelorData.{StandingAuras, Store}
  alias BezgelorProtocol.{CreatureView, ServerMessages}
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Scripts.FrostMelter
  alias BezgelorWorld.Zone.Creatures

  @quest 5061
  @thaw 7231
  @melter 28_356
  @jabbit 19_950
  @razortail 19_970
  @animals [@jabbit, 19_968, 19_969, @razortail]
  # The step's TargetGroup.
  @group 4127
  @deep_freeze 28_262
  # Its one row (Spell4Effects), which draws the block of ice.
  @ice 48_594
  # LocalizedText: "The sudden thawing process kills the animal.", "The animal, confused and disoriented, attacks you.",
  # "Terrified by the thawing process, the animal runs for its life."
  @dies 175_184
  @attacks 175_185
  @runs 175_186
  # Spell4CastResult Prereq_TargetCast.
  @target_prerequisite 0x119
  @friendly 219
  # A Warm-Weather Jabbit's spawn in Whitespring Fields (NexusForever spawn 546, world 51).
  @at {4800.405, -916.5729, 248.5747}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the frost melter is the ability of the step while it is open" do
    assert ZoneAbilities.spell_for(@thaw) == @melter
    assert ZoneAbilities.radius(@melter) == 10.0
    assert {@melter, @thaw} in Abilities.wanted(log([0]))
    refute {@melter, @thaw} in Abilities.wanted(log([7]))
  end

  test "the shock collar is the ability of A Shocking Solution's step" do
    assert ZoneAbilities.spell_for(8920) == 31_756
    assert ZoneAbilities.radius(31_756) == 16.0
  end

  test "a melter cast at a frozen jabbit thaws it: the step counts" do
    zone = start_zone()
    unit = animal(zone, @jabbit)
    {id, guid} = join(zone, unit)
    melt(zone, guid, unit)
    assert eventually(fn -> progress(id) == [1] end, 8_000)
  end

  describe "the ice" do
    test "is what the melter asks of its target, and every animal of the step stands in it" do
      asked = @melter |> Store.get_spell4_casting() |> Map.fetch!(:prerequisiteIdTargetCast)
      # (UnderSpell, Equal)
      assert {:ok, %{prerequisiteTypeId0: 15, prerequisiteComparisonId0: 1, value0: @deep_freeze}} =
               Store.get(:prerequisites, asked)

      {:ok, group} = Store.get_target_group(@group)
      assert group |> Map.values() |> Enum.filter(&(&1 in @animals)) |> Enum.sort() == @animals

      for creature <- @animals,
          do: assert(StandingAuras.get(creature) == @deep_freeze, "creature #{creature}")
    end

    test "is shown with the animal, as a cast that does not end, with the row that draws it" do
      zone = start_zone()

      for creature <- @animals do
        unit = animal(zone, creature)
        packets = shown(zone, unit)
        cast = StandingAuras.cast_id(unit)

        assert [:server_spell_finish, :server_spell_start, :server_spell_go] =
                 packets |> Enum.map(&elem(&1, 0)) |> Enum.take(-3),
               "creature #{creature}"

        assert %{cast_id: ^cast, spell4_id: @deep_freeze, caster_id: ^unit} =
                 ServerMessages.decode(:server_spell_start, packets[:server_spell_start])

        assert %{cast_id: ^cast, targets: [%{unit_id: ^unit}]} =
                 ServerMessages.decode(:server_spell_go, packets[:server_spell_go])

        # (the one target's effects: their count and the first one's Spell4Effects row, after 205 bits)
        bits = :binary.decode_unsigned(packets[:server_spell_go], :little) >>> 205
        assert {bits &&& 0xFF, bits >>> 8 &&& 0x7FFFF} == {1, @ice}
      end
    end

    test "gone, the melter is refused as the client refuses it, and nothing counts" do
      zone = start_zone()
      unit = animal(zone, @razortail)
      Instance.update_creature(zone, unit, &StandingAuras.over(&1, @deep_freeze))
      refute Keyword.has_key?(shown(zone, unit), :server_spell_start)

      {id, guid} = join(zone, unit)
      melt(zone, guid, unit)

      result =
        ServerMessages.decode(:server_spell_cast_result, await_packet(:server_spell_cast_result))

      assert result.result == @target_prerequisite
      assert progress(id) == [0]
    end
  end

  describe "an animal the thaw kills" do
    setup do: thawed(:dies)

    test "counts, loses its ice, and dies with no experience for the player", ctx do
      packets = collect_packets_for(1_500)
      assert ends_ice?(packets, ctx.unit)
      assert panels(packets) == [@dies]
      assert creature(ctx.zone, ctx.unit).ai.state == :dead
      refute Keyword.has_key?(packets, :server_experience_gained)
      refute Keyword.has_key?(packets, :server_entity_faction)
      assert progress(ctx.id) == [1]
    end

    test "is back in its ice after its time", ctx do
      assert eventually(fn -> creature(ctx.zone, ctx.unit).ai.state == :dead end, 2_000)
      back(ctx)
    end
  end

  describe "an animal that attacks" do
    setup do: thawed(:attacks)

    test "counts, loses its ice, turns hostile and fights the player", ctx do
      assert eventually(fn -> creature(ctx.zone, ctx.unit).ai.state == :combat end, 2_000)
      assert Map.has_key?(creature(ctx.zone, ctx.unit).ai.threat_table, ctx.guid)
      packets = collect_packets_for(500)
      assert ends_ice?(packets, ctx.unit)
      assert panels(packets) == [@attacks]
      assert Keyword.has_key?(packets, :server_entity_faction)
      refute Keyword.has_key?(shown(ctx.zone, ctx.unit), :server_spell_start)
      assert progress(ctx.id) == [1]
    end

    test "is back in its ice after its time when the player has killed it", ctx do
      assert eventually(fn -> creature(ctx.zone, ctx.unit).ai.state == :combat end, 2_000)
      damage(ctx.zone, ctx.unit, ctx.guid, 1_000_000)
      # (an ordinary foe: one the thaw kills gives none)
      await_packet(:server_experience_gained)
      assert eventually(fn -> creature(ctx.zone, ctx.unit).ai.state == :dead end, 2_000)
      back(ctx)
      assert progress(ctx.id) == [1], "the kill is no second thaw"
    end

    test "leaves once its fight is over and it lives, to come back in its ice", ctx do
      assert eventually(fn -> creature(ctx.zone, ctx.unit).ai.state == :combat end, 2_000)
      # (the player is gone: as near as they were it would attack again)
      {x, y, z} = @at
      Instance.player_moved(ctx.zone, ctx.guid, {x + 300.0, y, z}, nil)
      Instance.update_creature(ctx.zone, ctx.unit, &put_in(&1.ai.threat_table, %{}))
      assert eventually(fn -> creature(ctx.zone, ctx.unit).ai.state == :dead end, 12_000)
      respawned(ctx)
    end
  end

  describe "an animal that runs" do
    setup do: thawed(:runs)

    test "counts, loses its ice, runs away from the player and is gone", ctx do
      assert eventually(fn -> creature(ctx.zone, ctx.unit).ai.state == :dead end, 7_000)
      packets = collect_packets(200)
      assert ends_ice?(packets, ctx.unit)
      assert panels(packets) == [@runs]
      refute Keyword.has_key?(packets, :server_entity_faction)

      assert [samples] =
               for(
                 {_, {:pose, unit, samples}} <- actions(ctx.zone),
                 unit == ctx.unit,
                 do: samples
               )

      {_, first, _} = hd(samples)
      {_, last, _} = List.last(samples)
      player = beside(@at)
      assert_in_delta flat(last, player) - flat(first, player), 21.0, 1.0
      assert progress(ctx.id) == [1]
      back(ctx)
    end
  end

  describe "several casts" do
    for {outcome, panel} <- [dies: @dies, attacks: @attacks, runs: @runs] do
      test "of two players at one animal count for both, and it is thawed once: #{outcome}" do
        zone = start_zone(scripts: [melter(unquote(outcome))])
        unit = animal(zone, @razortail)
        {one, first} = join(zone, unit)
        {two, second} = join(zone, unit)
        melt(zone, first, unit)
        melt(zone, second, unit)
        packets = collect_packets_for(6_500)
        assert {progress(one), progress(two)} == {[1], [1]}
        # (both see what the zone sends: one thaw is one panel)
        assert panels(packets) == [unquote(panel)]
      end
    end

    test "of one player at one animal count once" do
      zone = start_zone(scripts: [melter(:attacks)])
      unit = animal(zone, @razortail)
      {id, guid} = join(zone, unit)
      melt(zone, guid, unit)
      assert eventually(fn -> progress(id) == [1] end, 8_000)
      melt(zone, guid, unit)
      collect_packets_for(4_500)
      assert progress(id) == [1]
    end
  end

  test "the three outcomes are equally likely unless the binding names one" do
    drawn = for _ <- 1..600, do: FrostMelter.outcome(nil)
    counts = Enum.frequencies(drawn)
    assert counts |> Map.keys() |> Enum.sort() == [:attacks, :dies, :runs]
    # (200 each; 5 standard deviations are 58)
    for {outcome, n} <- counts, do: assert(n in 130..270, "#{outcome}: #{n}")
    assert FrostMelter.outcome(%{outcome: :runs}) == :runs
    assert {FrostMelter, nil} in BezgelorWorld.Script.Registry.lookup(:spell, @melter)
  end

  defp melter(outcome), do: {:spell, [@melter], FrostMelter, %{outcome: outcome}}

  # A player whose melter has just thawed a Razortail with that outcome.
  defp thawed(outcome) do
    zone = start_zone(scripts: [melter(outcome)])
    unit = animal(zone, @razortail)
    {id, guid} = join(zone, unit)
    melt(zone, guid, unit)
    assert eventually(fn -> progress(id) == [1] end, 8_000)
    {:ok, zone: zone, unit: unit, id: id, guid: guid}
  end

  defp animal({world_id, _}, creature),
    do:
      spawn_creature(world_id, @at,
        creature_id: creature,
        faction: @friendly,
        level: 23,
        health: 5_000
      )

  defp join(zone, unit) do
    id = 74_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    connection = connection()
    guid = enter(zone, connection, id: id, position: beside(@at), character: [level: 24])
    view(unit, connection)
    collect_packets(200)
    {id, guid}
  end

  defp beside({x, y, z}), do: {x + 3.0, y, z}

  defp melt(zone, guid, unit),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @melter,
        target_id: unit,
        client_cast_id: 7
      })

  defp creature(zone, unit), do: Instance.get_creature(zone, unit)

  # What somebody who comes to see the unit now is sent.
  defp shown(zone, unit),
    do: zone |> creature(unit) |> Creatures.view_state() |> CreatureView.packets_for()

  defp ends_ice?(packets, unit) do
    cast = StandingAuras.cast_id(unit)

    Enum.any?(packets, fn {op, data} ->
      op == :server_spell_finish and ServerMessages.decode(op, data).cast_id == cast
    end)
  end

  # The LocalizedText ids of the story panels shown (the message's first uint32).
  defp panels(packets),
    do:
      for({:server_story_panel_custom_show, <<text::little-32, _::binary>>} <- packets, do: text)

  # It comes back as it was, and who is near is shown the ice again, whether the client still has the body or not.
  defp back(%{unit: unit} = ctx) do
    collect_packets(100)
    respawned(ctx)

    assert %{spell4_id: @deep_freeze, caster_id: ^unit} =
             ServerMessages.decode(:server_spell_start, await_packet(:server_spell_start))
  end

  # Friendly, in its ice, at its place.
  defp respawned(%{zone: zone, unit: unit}) do
    send(pid(zone), {:respawn_creature, unit})
    assert eventually(fn -> creature(zone, unit).ai.state != :dead end, 2_000)
    c = creature(zone, unit)
    assert c.entity.position == @at
    refute Map.has_key?(c, :turned_from)
    refute Map.has_key?(c, :script_flags)
    assert c.spawn_def.faction1 == @friendly

    assert %{spell4_id: @deep_freeze} =
             ServerMessages.decode(
               :server_spell_start,
               Keyword.fetch!(shown(zone, unit), :server_spell_start)
             )
  end

  defp pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
