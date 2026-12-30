defmodule BezgelorWorld.Combat.CreatureAbilitiesTest do
  @moduledoc """
  Unscripted creatures cast their abilities, in a real zone instance (real timers, the
  creature AI and the spell pipeline): a Famished Boreal Snowstalker (a Yeti) given the
  Yeti's Melee Charged Attack (3943, a 3 s cast) as an ability casts it between its
  swings, not before the opening window, and stands for its cast bar. A creature a
  script has taken charge of (its auto-attack set) does not. Before, every unscripted
  creature only swung its auto-attack.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.CreatureAbilities
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat, Creatures, Instance}

  # The CombatCase creature: a level 3 Famished Boreal Snowstalker.
  @snowstalker 11441
  # [Brawler] Yeti - Melee Charged Attack: a 3 s creature cast (Spell4).
  @charged_attack 3943
  # Yeti - Ice Breath: a 3.8 s creature cast with no cooldown of its own (that of 3943 is 15 s), so the least one counts.
  @ice_breath 55_635
  @pos {1000.0, 10.0, 1000.0}

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    # The ability list, as the data or a designed override would give it (the file is
    # read again when the test ends).
    CreatureAbilities.put_index(%{@snowstalker => {:designed, [@charged_attack]}})

    on_exit(fn ->
      CreatureAbilities.reload()
    end)

    {:ok, zone: zone, world_id: world_id}
  end

  defp now, do: System.monotonic_time(:millisecond)

  # The Spell4 id of a ServerSpellStart (after the uint32 cast id, 18 bits).
  defp spell4_of(data) do
    {:ok, _cast_id, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, spell4, _} = PacketReader.read_bits(r, 18)
    spell4
  end

  defp started?(packets, spell4),
    do:
      Enum.any?(packets, fn {opcode, data} ->
        opcode == :server_spell_start and spell4_of(data) == spell4
      end)

  defp fight(ctx) do
    yaw = 0.0
    player = enter_player(ctx.zone, 1, position: @pos, yaw: yaw, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, yaw, 3.0), health: 1_000_000)
    view(creature, zone_state(ctx.zone).player_info[player].connection)
    {player, creature}
  end

  test "the Yeti ability is one: not an auto-attack, it has effects" do
    assert [%{spell4_id: @charged_attack, stand_ms: stand}] =
             CreatureAbilityRotation.for_creature(@snowstalker, [])

    assert stand > 0
  end

  # Player report (#4026, #1645): the Landing Site's Yeti Snowstalker (51126) breathed with a cone on the ground one time and
  # without one the next. The breath without a cone, Freeze Breath (47146), hurts nobody: it is of the staged fights.
  test "the Landing Site's yeti breathes on a player only with its cone on the ground" do
    CreatureAbilities.reload()
    freeze_breath = 47_146
    swings = CreatureCombat.auto_attacks(51_126)

    assert freeze_breath in CreatureAbilities.spell_ids(51_126)
    assert BezgelorData.Store.get_spell4_telegraphs(freeze_breath) == []
    assert freeze_breath in CreatureAbilityRotation.held_back(51_126, swings)

    cast = for a <- CreatureAbilityRotation.for_creature(51_126, swings), do: a.spell4_id
    assert @ice_breath in cast
    refute freeze_breath in cast
    assert [_ | _] = BezgelorData.Store.get_spell4_telegraphs(@ice_breath)
  end

  test "an unscripted creature casts its ability between its swings and stands for it", ctx do
    {player, creature} = fight(ctx)
    flush_sent()
    t0 = now()
    Instance.creature_enter_combat(ctx.zone, creature, player)

    eventually(
      fn -> started?(collect(200, 1), @charged_attack) end,
      12_000,
      "the creature never cast its ability"
    )

    t1 = now()

    # Not in the opening window (the first ability of one that fights alone comes up 2 to 4 s after it reaches the player).
    {low, _high} = CreatureAbilityRotation.timings().alone_first_use_ms
    assert t1 - t0 >= low, "cast #{t1 - t0} ms into the fight"

    # It stands for the 3 s cast bar.
    c = creature(ctx.zone, creature)
    assert is_integer(c[:casting_until]) and c.casting_until > now(), "not standing for its cast"
    assert c.ai.state == :combat

    # It swings too: the player was hit.
    eventually(fn -> player(ctx.zone, player).health < 1_000_000 end, 6_000, "never swung")
    assert_consistent(ctx.zone)
  end

  test "an ability comes up again after 8 s; 10 s up to level 6, for a group's creature and in an instance", ctx do
    CreatureAbilities.put_index(%{@snowstalker => {:designed, [@ice_breath]}})
    {player, guid} = fight(ctx)
    Instance.creature_enter_combat(ctx.zone, guid, player)
    c = creature(ctx.zone, guid)
    {x, y, z} = at = c.entity.position
    c = %{c | ai: BezgelorCore.AI.enter_combat(BezgelorCore.AI.new(at, wander_enabled: false), 10)}

    # The least of many times from a cast to when the ability is up again.
    wait = fn level, creature_id, world_id ->
      target = %{
        position: {x, y, z + 2.0},
        hit_radius: 1.0,
        faction: 166,
        alive?: true,
        level: level,
        connection: nil,
        world_id: world_id,
        unseen: MapSet.new()
      }

      waits =
        for _ <- 1..60 do
          now = now()

          c =
            %{c | entity: %{c.entity | level: level, creature_id: creature_id}}
            |> Map.merge(%{ability_ready: %{@ice_breath => now}, ability_last_at: nil, next_attack_at: now})
            |> Map.delete(:casting_until)

          assert {c, [{^guid, %{spell4_id: @ice_breath}}]} = CreatureCombat.tick(c, %{10 => target}, now)
          c.ability_ready[@ice_breath] - now
        end

      Enum.min(waits)
    end

    # Creature2Difficulty: up to 6 a creature for one player, 7 to 12 one for a group.
    assert {:ok, %{difficulty_id: solo}} = BezgelorData.Store.get(:creatures, @snowstalker)
    assert solo in 1..6
    group = Enum.find(BezgelorData.Store.list(:creatures), &(&1.difficulty_id in 7..12)).id
    # "[BAM] Wildclaw Mauler - Grimvault": a Prime (6) by rank.
    assert {:ok, %{creature2DifficultyId: 6, description: "[BAM]" <> _}} = BezgelorData.Store.get_creature_full(62_140)
    # Of rank 6 too, and made for two or more: "Duo Boss" (the Dredger, Gnarls) and "Group Quest Target" (Hillscourge Horror).
    for id <- [18_630, 19_309, 25_302],
        do: assert({:ok, %{creature2DifficultyId: 6}} = BezgelorData.Store.get_creature_full(id))

    # Stormtalon's Lair, and an open world.
    assert BezgelorWorld.Instances.Rules.instanced?(382)
    refute BezgelorWorld.Instances.Rules.instanced?(22)

    assert wait.(7, @snowstalker, 22) in 8_000..8_999
    assert wait.(6, @snowstalker, 22) in 10_000..10_999
    assert wait.(50, group, 22) in 10_000..10_999
    for id <- [62_140, 18_630, 19_309, 25_302], do: assert(wait.(45, id, 22) in 10_000..10_999, "#{id}")
    assert wait.(20, @snowstalker, 382) in 10_000..10_999

    # What is not known counts as the longer one: no world, no row of the creature.
    assert wait.(7, @snowstalker, nil) in 10_000..10_999
    assert :error = BezgelorData.Store.get_creature_full(999_999_999)
    assert wait.(7, 999_999_999, 22) in 10_000..10_999
  end

  test "an ability with a recorded pause waits that long, the creature's others do not" do
    CreatureAbilities.reload()
    # Bloodtail's Spirit of Mist deflects nearly every hit for 10 s; the recordings show it about every 27 s.
    cooldown = for a <- CreatureAbilityRotation.for_creature(51_042, []), into: %{}, do: {a.spell4_id, a.cooldown_ms}
    assert %{82_282 => 26_653, 44_146 => other} = cooldown
    assert other < 26_653

    ability = %{spell4_id: 82_282, range: 0.0, stand_ms: 0, cooldown_ms: cooldown[82_282]}
    for long? <- [false, true], do: assert(CreatureAbilityRotation.used(%{}, ability, 0, long?)[82_282] >= 26_653)
  end

  test "an ability that would hit as its telegraph appears is held back" do
    CreatureAbilities.reload()
    index = CreatureAbilities.index()

    held =
      for {id, _} <- index,
          spell <- CreatureAbilityRotation.held_back(id, CreatureCombat.auto_attacks(id)),
          do: {id, spell}

    assert held != []

    for {id, spell} <- held do
      refute spell in Enum.map(
               CreatureAbilityRotation.for_creature(id, CreatureCombat.auto_attacks(id)),
               & &1.spell4_id
             )
    end

    # The Toxic Fraz's Ethereal Emission: its first phase runs 250 ms after its circles appear, and no recording shows
    # an ordinary creature cast it.
    {:ok, instant} = BezgelorData.Store.get(:spells, 53985)
    assert CreatureAbilityRotation.unwarned?(instant)
    assert 53985 in CreatureAbilityRotation.held_back(23301, CreatureCombat.auto_attacks(23301))
    # A 3 s cast is a warning.
    {:ok, charged} = BezgelorData.Store.get(:spells, @charged_attack)
    refute CreatureAbilityRotation.unwarned?(charged)
  end

  test "a series of hits that recordings show is cast, although its first hit comes as the telegraph appears" do
    CreatureAbilities.reload()

    casts =
      &Enum.map(CreatureAbilityRotation.for_creature(&1, CreatureCombat.auto_attacks(&1)), fn a ->
        a.spell4_id
      end)

    # Ground Pound: four hits, 0.2, 0.67, 1.1 and 1.6 s after its telegraph.
    {:ok, pound} = BezgelorData.Store.get(:spells, 34262)
    assert CreatureAbilityRotation.unwarned?(pound)

    # The Grimstone Digger was recorded casting it; the Shadetree Growler's archived page lists it.
    assert casts.(4148) == [34262]
    assert 34262 in casts.(32754)

    # The Crimson Spiderbot's Phaser Combo and the Slenderskin Crawler's Careful Coating.
    for {creature, spell} <- [{18901, 72728}, {30541, 57287}],
        do: assert(casts.(creature) == [spell])

    # Held: all of the Thundercall Guardian's Inner Fire lands at once, the Redmoon Corsair's snare lasts until its
    # next cast, the Firestorm Flamebot, the Icemaw Frostclaw and the Needlebrook Brute meet new players, the Creeping
    # Eyestalk's beam takes 104 % of a player's health, the warbots' Radiation Leak and Charged Blast 81 and 132 %, and the
    # Shoveljaw Boulderback's Rumble and Shake, which only a page lists, 36 %.
    for {creature, spell} <- [
          {14468, 75793},
          {61894, 53223},
          {51083, 72728},
          {16632, 53034},
          {30325, 53034},
          {38057, 46789},
          {2409, 53268},
          {24273, 58547},
          {24273, 58549},
          {24282, 58547},
          {24282, 58549}
        ],
        do: refute(spell in casts.(creature))
  end

  test "a captured creature casts the abilities with a telegraph that its page adds" do
    CreatureAbilities.reload()
    file = Path.join([:code.priv_dir(:bezgelor_data), "data", "creature_abilities.json"])
    creatures = file |> File.read!() |> Jason.decode!() |> Map.fetch!("creatures")
    added = for {id, %{"from_page" => spells}} <- creatures, spell <- spells, do: {String.to_integer(id), spell}

    # The Northern Wilds yeti's Ice Breath.
    assert {51_126, 55_635} in added

    for {creature, spell} <- added do
      swings = CreatureCombat.auto_attacks(creature)
      cast = for a <- CreatureAbilityRotation.for_creature(creature, swings), do: a.spell4_id
      assert spell in cast, "creature #{creature} does not cast #{spell}"
      {:ok, row} = BezgelorData.Store.get(:spells, spell)
      refute CreatureAbilityRotation.unwarned?(row), "creature #{creature}: #{spell}"
      assert BezgelorData.Store.get_spell4_telegraphs(spell) != [], "creature #{creature}: #{spell}"
    end
  end

  test "no creature casts its own swing, an auto-attack or a pet's list" do
    CreatureAbilities.reload()

    for {id, _} <- CreatureAbilities.index() do
      swings = CreatureCombat.auto_attacks(id)

      for %{spell4_id: spell4} <- CreatureAbilityRotation.for_creature(id, swings) do
        {:ok, spell} = BezgelorData.Store.get(:spells, spell4)
        refute spell4 in swings, "creature #{id} casts its swing #{spell4}"
        assert CreatureAbilityRotation.usable?(spell), "creature #{id}: #{spell4}"
      end
    end
  end

  test "an evade and a respawn start the cast timers again", ctx do
    {player, guid} = fight(ctx)
    Instance.creature_enter_combat(ctx.zone, guid, player)
    timers = %{ability_ready: %{@charged_attack => 0}, ability_last_at: now()}
    c = ctx.zone |> creature(guid) |> Map.merge(timers)

    # No one left on its threat list: it evades.
    {evaded, _casts} = CreatureCombat.tick(put_in(c.ai.threat_table, %{}), %{}, now())
    assert evaded.ai.state in [:evade, :idle]
    refute Map.has_key?(evaded, :ability_ready)
    refute Map.has_key?(evaded, :ability_last_at)

    cs = zone_state(ctx.zone).zone_creatures
    cs = %{cs | creatures: Map.update!(cs.creatures, guid, &Map.merge(&1, timers))}
    back = Creatures.respawn(cs, guid).creatures[guid]
    assert {back.ability_ready, back.ability_last_at} == {nil, nil}
  end

  test "the shipped lists give about two thousand creatures abilities they can cast" do
    CreatureAbilities.reload()

    abilities = fn id ->
      CreatureAbilityRotation.for_creature(id, CreatureCombat.auto_attacks(id))
    end

    casting = for {id, _list} <- CreatureAbilities.index(), abilities.(id) != [], do: id

    # The Algoroc boulderback 2409: its archived page lists six abilities.
    assert 2409 in casting

    # Of the spells that hit unwarned, only those that `unwarned` names count.
    assert length(casting) > 1_800, "#{length(casting)} creatures"
  end

  test "a creature a script has taken charge of does not use the generic abilities", ctx do
    {player, creature} = fight(ctx)
    :ok = Instance.update_creature(ctx.zone, creature, &Map.put(&1, :auto_attack, true))
    flush_sent()
    Instance.creature_enter_combat(ctx.zone, creature, player)

    # Past the latest first use (8 s) and a cast's start.
    {_low, high} = CreatureAbilityRotation.timings().first_use_ms
    packets = collect(high + 1_500, 1)

    refute started?(packets, @charged_attack), "the scripted creature cast the generic ability"
    assert player(ctx.zone, player).health < 1_000_000, "it no longer swings"
    assert_consistent(ctx.zone)
  end
end
