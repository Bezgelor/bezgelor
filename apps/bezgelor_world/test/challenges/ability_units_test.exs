defmodule BezgelorWorld.Challenges.AbilityUnitsTest.Field do
  @moduledoc false
  use BezgelorWorld.Script

  # A Crimson Intrusion Turret and a Fuelfuze Sentry.
  @impl true
  def on_add_to_map(%{type: :player}, _ctx),
    do: [{:spawn, 22_137, {8.0, 0.0, 0.0}}, {:spawn, 22_273, {0.0, 0.0, 8.0}}]

  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Challenges.AbilityUnitsTest.One do
  @moduledoc false
  use BezgelorWorld.Script

  # The unit the binding names, 4 m from where the player enters.
  @impl true
  def on_add_to_map(%{type: :player}, ctx), do: [{:spawn, args(ctx), {4.0, 0.0, 0.0}}]
  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Challenges.AbilityUnitsTest do
  @moduledoc """
  The ability of a running Ability challenge that is aimed at one unit is for the units of its
  challenge (`Challenge.ability_aimed?/3`), as the client has it by the spell's cast group (Spell4Base
  `targetGroupIdCastGroup`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Test.SpellPacketDecode

  # Turret Short Circuit, its EMP Pistol's Spell4, its turret, and a foe that is none.
  @challenge 208
  @emp 29_225
  @turret 22_137
  @other 22_273
  # SpellCastResult SpellPrerequisites
  @prerequisites 0x11

  # Challenge => units of its spell's cast group (Spell4Base targetGroupIdCastGroup). 1089's names a faction (1294).
  @cast_groups %{
    63 => [22_273, 61_703],
    79 => [
      35_216,
      21_003,
      21_004,
      21_559,
      21_560,
      21_955,
      21_001,
      21_534,
      35_251,
      20_995,
      20_997,
      19_291,
      19_377,
      21_558,
      61_578,
      61_579,
      61_508
    ],
    182 => [20_776, 19_888, 20_775, 20_779, 61_864],
    208 => [22_137],
    455 => [31_395],
    606 => [35_992, 35_998, 36_001, 36_026, 36_027, 36_155, 36_399, 36_400, 36_401, 36_402],
    690 => [39_944],
    1062 => [55_048],
    413 => [68_040, 45_937, 45_939, 68_038],
    417 => [27_414, 27_415],
    431 => [27_461, 28_038, 27_507, 27_669, 27_511, 54_395, 62_072, 62_074],
    466 => [30_482, 30_649],
    545 => [25_997, 61_947, 61_944],
    636 => [37_810],
    701 => [20_444, 20_445],
    703 => [40_593, 40_570, 40_540, 40_599],
    977 => [47_234, 47_235, 47_180, 48_045],
    1003 => [47_784, 47_785, 47_786, 47_787, 47_757, 47_758, 47_759] ++ Enum.to_list(47_762..47_770),
    1004 => [53_365],
    1057 => [26_374],
    1059 => [26_374],
    1060 => [26_374],
    1089 => [57_179, 63_526]
  }
  # Another challenge's unit, for each of them.
  @elsewhere 39_905

  @moduletag timeout: 120_000

  defp running(id), do: elem(Challenge.activate(%Challenge{}, id, 0, %{force: true}), 0)

  test "each is for every unit of its cast group, and for no other unit or player" do
    for {id, units} <- @cast_groups do
      s = running(id)
      spell = Challenge.ability_spell(id)

      for unit <- units,
          do: assert(Challenge.ability_aimed?(s, spell, unit), "#{id} at #{unit}")

      refute Challenge.ability_aimed?(s, spell, @elsewhere), "#{id} at another unit"
      refute Challenge.ability_aimed?(s, spell, nil), "#{id} at a player or at nothing"
      refute Challenge.ability_aimed?(%Challenge{}, spell, hd(units)), "#{id} not running"
    end
  end

  test "every aimed ability has its units here, but for the two the client gives none" do
    aimed =
      for %{id: id, challengeTypeEnum: 1} <- Store.list(:challenges),
          spell = Challenge.ability_spell(id),
          {:ok, spell4} <- [Store.get(:spells, spell)],
          Store.spell4_target_type(spell4) == 1,
          do: id

    assert Enum.sort(aimed) == Enum.sort([6, 844 | Map.keys(@cast_groups)])
  end

  test "one the client gives no units, or not aimed at a unit, asks nothing" do
    # Whipthorn Sampler (844) and Hear Ye, Hear Ye (457)
    for id <- [844, 457], unit <- [@elsewhere, nil],
        do: assert(Challenge.ability_aimed?(running(id), Challenge.ability_spell(id), unit))
  end

  test "no ability that is cast at an area or at the caster asks for a unit" do
    others =
      for %{id: id, challengeTypeEnum: 1} <- Store.list(:challenges),
          spell = Challenge.ability_spell(id),
          id not in [6, 844 | Map.keys(@cast_groups)],
          do: {id, spell}

    # (the five that quests and players use most)
    for pressed <- [{154, 26_731}, {480, 34_573}, {501, 34_673}, {709, 42_382}, {1046, 23_229}],
        do: assert(pressed in others)

    for {id, spell} <- others, unit <- [nil, @elsewhere],
        do: assert(Challenge.ability_aimed?(running(id), spell, unit), "#{id} at #{inspect(unit)}")
  end

  # (34573, the horn, needs a sleeper or a Dazeroot in reach: `watchers_warning_test.exs`. 26731 is an ability of the
  # quest "Fire Brigade" 4757 as well, which this player does not have.)
  for id <- [154, 501, 709, 1046] do
    @id id

    test "a press of #{id}'s ability without a unit is cast, as before" do
      zone = start_zone()
      info = Challenge.info(@id)

      guid =
        enter(zone, connection(),
          id: 79_000 + System.unique_integer([:positive]),
          health: 1_000_000,
          character: [level: 50, faction_id: 167, world_zone_id: info.restriction_zone]
        )

      _ = Instance.info(zone)
      assert activity(zone, {:challenge, guid, :unlock, @id, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, @id, 1}) == :ok
      collect_packets(300)
      fire(zone, guid, 0, 7, info.target)
      packets = collect_packets_for(2_000)
      assert for({7, _, result} <- cast_results(packets), result != 0, do: result) == []

      assert for(
               {:server_spell_confirm_cast, data} <- packets,
               %{client_cast_id: 7} <- [SpellPacketDecode.confirm(data)],
               do: :cast
             ) == [:cast]
    end
  end

  describe "in a zone" do
    setup do
      zone = start_zone(scripts: [{:map, :all, __MODULE__.Field, nil}])

      guid =
        enter(zone, connection(),
          id: 79_000 + System.unique_integer([:positive]),
          health: 100_000,
          character: [level: 19, faction_id: 167]
        )

      _ = Instance.info(zone)
      assert activity(zone, {:challenge, guid, :unlock, @challenge, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, @challenge, 1}) == :ok
      {:ok, zone: zone, guid: guid}
    end

    test "a press at another unit, at oneself or at nothing is refused; one at the turret counts", ctx do
      %{zone: zone, guid: guid} = ctx
      other = placed(zone, @other)
      turret = placed(zone, @turret)
      health = health(zone, @other)
      collect_packets(300)

      for {target, cast_id} <- [{other, 6}, {guid, 7}, {0, 8}] do
        fire(zone, guid, target, cast_id)
        results = cast_results(collect_packets_for(1_500))
        assert {cast_id, @emp, @prerequisites} in results, "unit #{target}"
      end

      assert count(zone, guid) == 0
      assert health(zone, @other) == health

      fire(zone, guid, turret, 9)
      assert eventually(fn -> count(zone, guid) == 1 end, 6_000), "the turret did not count"
    end
  end

  # Two abilities that a quest's step has as well (5825 and 5026), for a player who does not have the quest.
  for {id, area, unit} <- [{545, 1315, 25_997}, {701, 240, 20_444}] do
    @id id
    @area area
    @unit unit

    test "#{id}'s ability needs no quest: a press at its own unit #{unit} is cast, one at nothing is refused" do
      zone = start_zone(scripts: [{:map, :all, __MODULE__.One, @unit}])

      guid =
        enter(zone, connection(),
          id: 79_000 + System.unique_integer([:positive]),
          position: {3.5, 0.0, 0.0},
          health: 1_000_000,
          character: [level: 50, faction_id: 167, world_zone_id: @area]
        )

      _ = Instance.info(zone)
      assert activity(zone, {:challenge, guid, :unlock, @id, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, @id, 1}) == :ok
      spell = Challenge.ability_spell(@id)
      unit = placed(zone, @unit)
      collect_packets(300)

      fire(zone, guid, 0, 6, spell)
      assert {6, spell, @prerequisites} in cast_results(collect_packets_for(500))
      assert count(zone, guid, @id) == 0

      fire(zone, guid, unit, 7, spell)
      packets = collect_packets_for(4_000)
      assert for({7, ^spell, result} <- cast_results(packets), result != 0, do: result) == []
      assert count(zone, guid, @id) == 1
    end
  end

  # The abilities with a Damage row: challenge, its area, a unit of its cast group, the player's faction. No world has a
  # place for the units of 455 and 690 yet: here they stand like the others.
  for {id, area, unit, faction} <- [
        {63, 1014, 22_273, 167},
        {79, 463, 20_995, 166},
        {182, 1345, 20_776, 166},
        {208, 29, 22_137, 167},
        {455, 388, 31_395, 166},
        {606, 1949, 35_998, 167},
        {690, 2067, 39_944, 167},
        {1062, 2128, 55_048, 167}
      ] do
    @id id
    @area area
    @unit unit
    @faction faction

    test "a press of #{id}'s ability at its own unit #{unit} is cast, lands on it and counts" do
      zone = start_zone(scripts: [{:map, :all, __MODULE__.One, @unit}])

      guid =
        enter(zone, connection(),
          id: 79_000 + System.unique_integer([:positive]),
          health: 1_000_000,
          character: [level: 50, faction_id: @faction, world_zone_id: @area]
        )

      _ = Instance.info(zone)
      assert activity(zone, {:challenge, guid, :unlock, @id, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, @id, 1}) == :ok
      spell = Challenge.ability_spell(@id)
      unit = placed(zone, @unit)
      collect_packets(300)

      fire(zone, guid, unit, 7, spell)
      # (the longest cast of the eight takes 5 s)
      packets = collect_packets_for(7_000)

      refused = for {7, ^spell, result} <- cast_results(packets), result != 0, do: result
      assert refused == [], "refused"

      ids =
        for {:server_spell_confirm_cast, data} <- packets,
            %{client_cast_id: 7, server_unique_id: cast} <- [SpellPacketDecode.confirm(data)],
            do: cast

      assert [cast] = ids

      targets =
        for {:server_spell_go, data} <- packets,
            go = SpellPacketDecode.go(data),
            go.server_unique_id == cast,
            target <- go.target_ids,
            do: target

      assert unit in targets, "it landed on #{inspect(targets)}"

      # (one of them is done with its first unit)
      s = activity(zone, {:player_challenges, guid}).challenges

      assert (count(zone, guid, @id) || 0) >= 1 or s.records[@id].completion_count == 1,
             "it did not count"
    end
  end

  defp fire(zone, guid, target, cast_id, spell \\ @emp) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: spell,
      target_id: target,
      client_cast_id: cast_id,
      # (as the handler of the client's press asks: `QuestHandler.CastObjectiveAbility`)
      confirm_cast: true
    })
  end

  defp placed(zone, creature_id) do
    assert eventually(fn -> creatures_of(zone, creature_id, {0.0, 0.0, 0.0}) != [] end, 3_000)
    hd(creatures_of(zone, creature_id, {0.0, 0.0, 0.0})).entity.guid
  end

  defp health(zone, creature_id),
    do: hd(creatures_of(zone, creature_id, {0.0, 0.0, 0.0})).entity.health

  defp count(zone, guid, id \\ @challenge) do
    case activity(zone, {:player_challenges, guid}).challenges.active[id] do
      %{count: n} -> n
      nil -> nil
    end
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell, result}
    end
  end
end
