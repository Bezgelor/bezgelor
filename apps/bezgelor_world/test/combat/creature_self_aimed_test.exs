defmodule BezgelorWorld.Combat.CreatureSelfAimedTest do
  @moduledoc """
  A creature casts a spell the client aims at its caster at itself, when the spell has neither a telegraph nor damage
  (`Zone.CreatureAbilityRotation.aimed_at_self?/2`): Gnashing Jaws and Maul knocked the player down with
  nothing to step out of, and two more gave the player what was meant for the creature.

  Which spells of the creature lists that is, and which it is not (the 71 with damage); whom the creature's combat tick
  names as the target; and what each of the four does when its whole cast is played, at the creature and, as before,
  at the player.
  """
  # Not async: reads the shared creature lists, which other tests replace.
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat}

  @gnashing_jaws 44_804
  @maul 47_143
  @freeze_breath 47_146
  @bolster_shields 55_186
  @prey_mark 38_225

  # {what, Spell4, a creature that casts it}
  @self_aimed [
    {"Gnashing Jaws", @gnashing_jaws, 25_977},
    {"Gnashing Jaws", @gnashing_jaws, 27_878},
    {"Maul", @maul, 51_126},
    {"Maul", @maul, 11_948},
    {"Maul", @maul, 12_844},
    {"Bolster Shields", @bolster_shields, 35_993},
    {"Prey Damage Taken Increase", @prey_mark, 32_882},
    {"Prey Damage Taken Increase", @prey_mark, 33_385}
  ]

  # Freeze Breath fits the rule and is held back by name (`held_back/2`). These fit it too, but no fight shows it: Grendelus (33734) casts his by script, and Metal Maw Prime's add, the
  # Destructo Drone (58649), is gone before its first cast.
  @never_seen [63_556, 83_006]

  # The spells of the creature lists the client aims at the caster, with no telegraph of their own, that do damage,
  # themselves or through a Proxy: dungeon, adventure, raid and world bosses' attacks for the most part.
  @damaging [
    28_792,
    29_248,
    29_294,
    30_693,
    33_921,
    35_914,
    36_172,
    36_367,
    39_078,
    39_682,
    39_800,
    39_955,
    39_967,
    40_540,
    40_599,
    40_692,
    40_708,
    41_713,
    43_372,
    43_692,
    43_865,
    44_886,
    45_763,
    47_279,
    47_483,
    47_745,
    47_858,
    50_294,
    52_949,
    52_959,
    53_076,
    57_838,
    60_442,
    60_614,
    61_497,
    62_864,
    62_947,
    63_114,
    63_569,
    64_846,
    64_879,
    66_490,
    66_694,
    69_877,
    69_962,
    70_225,
    71_447,
    71_575,
    71_709,
    71_865,
    72_140,
    72_142,
    72_358,
    73_137,
    73_196,
    73_205,
    73_208,
    74_591,
    76_101,
    76_109,
    76_111,
    76_164,
    76_201,
    76_262,
    76_300,
    76_742,
    77_139,
    79_641,
    79_892,
    81_783,
    82_831
  ]

  @player 0x2000_0001
  @creature 0x4000_0100
  @origin {0.0, 0.0, 0.0}
  @max_health 100_000_000

  setup do
    CreatureAbilities.reload()
    :ok
  end

  defp spell(id) do
    {:ok, spell} = Store.get(:spells, id)
    spell
  end

  defp at_self?(id, exceptions \\ %{}),
    do: CreatureAbilityRotation.aimed_at_self?(spell(id), exceptions)

  defp abilities_of(creature_id),
    do:
      CreatureAbilityRotation.for_creature(creature_id, CreatureCombat.auto_attacks(creature_id))

  # In front of the creature, which faces along yaw 0.
  defp ahead(distance), do: Telegraph.point_for_telegraph(@origin, :math.pi() / 2, distance)

  # -- which spells ---------------------------------------------------------------------------------------

  test "of all the creature lists, these spells and no others are cast at the creature itself" do
    found =
      for {creature_id, _} <- CreatureAbilities.index(),
          %{at_self: true, spell4_id: spell4_id} <- abilities_of(creature_id),
          uniq: true,
          do: spell4_id

    expected = Enum.uniq(for {_, id, _} <- @self_aimed, do: id) ++ @never_seen
    assert Enum.sort(found) == Enum.sort(expected)
  end

  test "none of the 71 with damage is, on any creature's list" do
    assert length(Enum.uniq(@damaging)) == 71
    listed = for {_, {_, ids}} <- CreatureAbilities.index(), id <- ids, into: MapSet.new(), do: id

    for id <- @damaging do
      assert Store.spell4_target_type(spell(id)) in [0, 2],
             "Spell4 #{id} is not aimed at its caster: a wrong list"

      assert Store.get_spell4_telegraphs(id) == [], "Spell4 #{id} has a telegraph: a wrong list"
      assert MapSet.member?(listed, id), "Spell4 #{id} is on no creature's list any more"

      refute at_self?(id),
             "Spell4 #{id} does damage and would be cast at the creature itself: it would hit nobody"
    end
  end

  test "a spell named as an exception is cast at the target again, and only that one" do
    exceptions = %{@maul => "a recording"}
    assert at_self?(@maul)
    refute at_self?(@maul, exceptions)
    assert at_self?(@freeze_breath, exceptions)
    assert at_self?(@gnashing_jaws, exceptions)
  end

  # -- whom the combat tick names -------------------------------------------------------------------------

  # The cast request of a creature in combat with the player 2 m away, `spell4_id` come up.
  defp cast_of(creature_id, spell4_id) do
    now = System.monotonic_time(:millisecond)

    c =
      %{
        entity: %Entity{
          guid: @creature,
          type: :creature,
          creature_id: creature_id,
          level: 3,
          health: 100_000,
          max_health: 100_000,
          position: @origin,
          rotation: {0.0, 0.0, 0.0}
        },
        ai: AI.enter_combat(AI.new(@origin, wander_enabled: false), @player),
        spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
        spawn_position: @origin
      }
      |> CreatureCombat.entered_combat(@origin)
      |> Map.put(:ability_ready, %{spell4_id => now})

    target = %{
      position: {0.0, 0.0, 2.0},
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 3,
      connection: nil,
      unseen: MapSet.new()
    }

    {_c, casts} = CreatureCombat.tick(c, %{@player => target}, now)
    assert [{@creature, %{spell4_id: ^spell4_id} = request}] = casts
    request
  end

  for {what, spell4_id, creature_id} <- @self_aimed do
    test "creature #{creature_id} casts #{what} (#{spell4_id}) at itself" do
      assert cast_of(unquote(creature_id), unquote(spell4_id)).target_id == @creature
    end
  end

  test "an attack is cast at the player, aimed at its caster by the client or not" do
    # Wired Icetail Screecher 61909: Aerial Bombardment, target type 2, its damage in the spell it proxies.
    assert cast_of(61_909, 47_858).target_id == @player
    # Yeti Frostclaw 12844: Claw Slam, a telegraphed 3.3 s cast.
    assert cast_of(12_844, 55_632).target_id == @player
  end

  # -- what the cast does ---------------------------------------------------------------------------------

  @unit %{
    entity_type: 0,
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    level: 3,
    health: @max_health,
    max_health: @max_health,
    shield: 0,
    max_shield: 0,
    properties: %{},
    alive?: true,
    auras: []
  }

  defp caster_unit do
    Map.merge(@unit, %{
      guid: @creature,
      type: :creature,
      creature_id: 51_126,
      position: @origin,
      faction: 691,
      properties: %{35 => 1_000.0, 36 => 1_000.0},
      abilities: [],
      action_set: [],
      vitals: %{},
      class: nil
    })
  end

  defp player_unit,
    do:
      Map.merge(@unit, %{
        guid: @player,
        type: :player,
        entity_type: 20,
        position: ahead(2.0),
        faction: 166
      })

  # A whole cast, every execution and every spell it proxies, with the player 2 m in front.
  defp play(spell4_id, target_id) do
    units = [caster_unit(), player_unit()]

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn _low, high -> high - 1 end
    }

    request = %{
      spell4_id: spell4_id,
      target_id: target_id,
      target_position: ahead(2.0),
      user_initiated: false
    }

    {caster, actions} = Caster.cast(Caster.new(), request, caster_unit(), 0, world)
    run(caster, due(actions, 0), actions, world, 60)
  end

  defp run(_caster, [], actions, _world, _left), do: actions
  defp run(_caster, _due, actions, _world, 0), do: actions

  defp run(caster, due, actions, world, left) do
    [{at, step} | rest] = Enum.sort_by(due, &elem(&1, 0))

    {caster, more} =
      case step do
        {:execute, cast_id} -> Caster.execute(caster, cast_id, caster_unit(), at, world)
        {:cast, request} -> Caster.cast(caster, request, caster_unit(), at, world)
      end

    run(caster, rest ++ due(more, at), actions ++ more, world, left - 1)
  end

  defp due(actions, now) do
    Enum.flat_map(actions, fn
      {:schedule, delay, cast_id} -> [{now + delay, {:execute, cast_id}}]
      {:delayed_cast, delay, request} -> [{now + delay, {:cast, request}}]
      _ -> []
    end)
  end

  # What a cast leaves on unit `guid`: the CC state of each aura, nil for an aura without one.
  defp auras_on(actions, guid) do
    Enum.flat_map(actions, fn
      {:impact, _ms, ^guid, held, _blocked} -> auras_on(held, guid)
      {:apply_aura, ^guid, aura} -> [aura[:cc_state]]
      _ -> []
    end)
  end

  @knockdown 8

  for {what, spell4_id} <- [
        {"Gnashing Jaws", @gnashing_jaws},
        {"Maul", @maul}
      ] do
    test "#{what} (#{spell4_id}) knocks nobody down, cast at the creature itself" do
      # Cast at the player it does: the cast played here is one that can.
      assert @knockdown in auras_on(play(unquote(spell4_id), @player), @player)

      actions = play(unquote(spell4_id), @creature)
      assert auras_on(actions, @player) == []
      refute @knockdown in auras_on(actions, @creature)
    end
  end

  for {what, spell4_id} <- [
        {"Bolster Shields", @bolster_shields},
        {"Prey Damage Taken Increase", @prey_mark}
      ] do
    test "#{what} (#{spell4_id}) lands on the creature and not on the player" do
      assert auras_on(play(unquote(spell4_id), @player), @player) != []

      actions = play(unquote(spell4_id), @creature)
      assert auras_on(actions, @creature) != []
      assert auras_on(actions, @player) == []
    end
  end
end
