defmodule BezgelorWorld.Spell.CasterCenteredAreaTest do
  @moduledoc """
  A spell the server casts for a player at the player, with no telegraph and a target mechanic that is its caster,
  takes its area round the caster (`BezgelorWorld.Spell.AoeTargets.starts_at_caster?/1`, `Spell.Caster`
  `round_caster/2`, GitHub #2911): its AoE constraints' radius, the units it is for, at most its count. With the
  client's tables: Urgency's 41704 / 41705, Meltdown 60796, My Turn 41021, Rejuvenating Rain 43206, and, from a
  dying player in a real zone, From the Grave 57807 and Final Salvo 61169.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorData.Store
  alias BezgelorWorld.CombatCase
  alias BezgelorWorld.Spell.{AoeTargets, Caster, PlayerProperties, Unit, Vital}
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log

  @urgency_damage 41_704
  @urgency_heal 41_705
  @meltdown 60_796
  @my_turn 41_021
  @rejuvenating_rain 43_206
  @from_the_grave 57_806
  @from_the_grave_heal 57_807
  @final_salvo 56_710
  @final_salvo_absorb 61_169

  @cc_state_set 0x04
  @shield_overload 0x40

  @caster 0x2000_0001
  @pos {100.0, 0.0, 100.0}
  @exile 167
  @hostile 166

  describe "a living caster" do
    # {name, spell, class, radius, count, what the row does to a foe}
    for {name, id, class, radius, count, kind} <- [
          {"Urgency's damage", @urgency_damage, 4, 5.0, 5, :damage},
          {"Meltdown's damage", @meltdown, 4, 10.0, 5, :damage},
          {"Meltdown's Overload", @meltdown, 4, 10.0, 5, {:aura, @shield_overload}},
          {"My Turn's Stun", @my_turn, 5, 5.0, 5, {:aura, @cc_state_set}}
        ] do
      test "#{name} takes the #{count} closest foes within #{radius} m, and no ally" do
        caster = player(@caster, unquote(class), @pos)
        foes = for n <- 1..7, do: creature(0x4000_0010 + n, at(0.5 * n, 50.0 * n))
        ally = player(0x2000_0011, 4, at(0.2, 0.0))

        assert hit(unquote(id), unquote(Macro.escape(kind)), caster, [ally | Enum.reverse(foes)]) ==
                 foes |> Enum.take(unquote(count)) |> guids()

        # A foe is inside by its hit radius (1 m).
        inside = creature(0x4000_0021, at(unquote(radius) + 0.9))
        outside = creature(0x4000_0022, at(unquote(radius) + 1.1))

        assert hit(unquote(id), unquote(Macro.escape(kind)), caster, [outside, inside]) == [
                 inside.guid
               ]
      end
    end

    test "Urgency's heal takes the caster once and the 4 closest allies within 5 m, and no foe" do
      medic = player(@caster, 4, @pos)
      allies = for n <- 1..6, do: player(0x2000_0010 + n, 4, at(0.5 * n, 50.0 * n))
      foe = creature(0x4000_0011, at(0.2, 0.0))
      outside = player(0x2000_0021, 4, at(6.1))

      assert hit(@urgency_heal, :heal, medic, [foe, outside | allies]) ==
               [medic.guid | allies |> Enum.take(4) |> guids()]

      assert hit(@urgency_heal, :heal, medic, [outside]) == [medic.guid]
    end

    # "restore ... health to self and $(spell=43206.aoeTc) allies": the count (2) is the allies'.
    test "Rejuvenating Rain heals the caster once and 2 allies within 5 m" do
      engineer = player(@caster, 2, @pos)
      near = player(0x2000_0011, 4, at(1.0))
      outside = player(0x2000_0021, 4, at(6.1))

      assert hit(@rejuvenating_rain, :heal, engineer, [near, outside]) == [
               engineer.guid,
               near.guid
             ]

      allies = for n <- 1..5, do: player(0x2000_0010 + n, 4, at(0.5 * n, 50.0 * n))
      healed = hit(@rejuvenating_rain, :heal, engineer, allies)
      assert length(healed) == 3
      assert engineer.guid in healed
    end

    test "a cast that names no unit takes the same area" do
      foe = creature(0x4000_0011, at(3.0))

      assert hit(@urgency_damage, :damage, player(@caster, 4, @pos), [foe], %{target_id: 0}) == [
               foe.guid
             ]
    end
  end

  describe "a dying caster, in a zone" do
    setup do
      {zone, _world_id} = CombatCase.start_zone()
      {:ok, zone: zone}
    end

    test "From the Grave heals the allies within 20 m, and the Esper still dies", %{zone: zone} do
      {esper, near, far} = trio(zone, 3, 25.0)
      hold(zone, esper, @from_the_grave)
      kill(zone, esper)

      CombatCase.eventually(
        fn -> health(zone, near) > 5_000 end,
        3_000,
        "From the Grave did not heal the ally 2 m away"
      )

      # Regeneration only.
      assert health(zone, far) < 5_000
      CombatCase.eventually(fn -> dead?(zone, esper) end, 3_000, "the Esper never died")
    end

    test "Final Salvo shields the allies within 30 m, not the one farther away", %{zone: zone} do
      {spellslinger, near, far} = trio(zone, 7, 35.0)
      hold(zone, spellslinger, @final_salvo)
      kill(zone, spellslinger)

      CombatCase.eventually(
        fn -> aura?(zone, near, @final_salvo_absorb) end,
        3_000,
        "Final Salvo gave the ally 2 m away no absorb"
      )

      refute aura?(zone, far, @final_salvo_absorb)
      assert dead?(zone, spellslinger)
    end

    test "without the AMP a death heals and shields nobody", %{zone: zone} do
      {esper, near, _far} = trio(zone, 3, 25.0)
      kill(zone, esper)
      Process.sleep(700)
      assert health(zone, near) < 5_000
      refute aura?(zone, near, @final_salvo_absorb)
    end
  end

  describe "what keeps the strict reading" do
    # Its only telegraph is phase 1's (phaseFlags 2): in a phase without one it takes nobody, not its circle.
    test "a spell with a telegraph of its own, in a phase that has none" do
      assert [%{phaseFlags: 2}] = Store.get_spell4_telegraphs(40_777)
      refute 40_777 |> spell4() |> AoeTargets.starts_at_caster?()
    end

    test "a press: only a cast the server makes is placed at the caster" do
      medic = player(@caster, 4, @pos)
      foe = creature(0x4000_0011, at(1.0))

      assert hit(@urgency_damage, :damage, medic, [foe], %{
               user_initiated: true,
               client_cast_id: 7
             }) == []
    end

    test "a cast at another unit takes the circle round that unit, not round the caster" do
      medic = player(@caster, 4, @pos)
      beside = creature(0x4000_0011, at(1.0))
      aimed = creature(0x4000_0012, at(15.0))
      next = creature(0x4000_0013, at(17.0))

      assert hit(@urgency_damage, :damage, medic, [beside, aimed, next], %{target_id: aimed.guid}) ==
               [aimed.guid, next.guid]
    end

    test "a creature's cast on itself" do
      boss = creature(@caster + 0x2000_0000, @pos)
      assert hit(@urgency_damage, :damage, boss, [player(0x2000_0011, 4, at(1.0))]) == []
    end

    test "a spell that looks for a unit by a Proxy, has a prerequisite for its units, or counts its caster" do
      starts? = fn id -> id |> spell4() |> AoeTargets.starts_at_caster?() end

      for id <- [
            @urgency_damage,
            @urgency_heal,
            @meltdown,
            @my_turn,
            @rejuvenating_rain,
            @from_the_grave_heal,
            @final_salvo_absorb
          ],
          do: assert(starts?.(id), "#{id}")

      # False Retreat's return, "Artillery Bot - Port to Caster": Proxy rows at one unit up to 100 and 1000 m away.
      refute starts?.(39_252)
      refute starts?.(70_703)
      # The Artillery Bot's cooldown reset.
      refute starts?.(70_699)
      # The Bruiser Bot's Blitz damage: AoE target prerequisite 22204.
      refute starts?.(51_322)
      # Companionship: target mechanic flag 0x20.
      refute starts?.(42_223)
      # Esper Crush's proxy: its mechanic is not its caster.
      refute starts?.(42_297)
    end
  end

  # -- a real zone --------------------------------------------------------------------------

  # A dying player of `class`, an ally 2 m from it and one `far` m away, both at 1000 health of 100000.
  defp trio(zone, class, far) do
    at = {1000.0, 10.0, 1000.0}

    dying =
      CombatCase.enter_player(zone, 1, class: class, level: 50, position: at, health: 100_000)

    [near, far] =
      for {id, distance} <- [{2, 2.0}, {3, far}] do
        guid =
          CombatCase.enter_player(zone, id,
            class: 4,
            level: 50,
            position: CombatCase.ahead(at, 0.0, distance),
            health: 100_000
          )

        CombatCase.set_player_health(zone, guid, 1_000)
        guid
      end

    {dying, near, far}
  end

  # Put the AMP's DelayDeath aura on the player.
  defp hold(zone, guid, spell4_id) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: spell4_id,
      target_id: guid,
      user_initiated: false
    })

    CombatCase.eventually(
      fn -> aura?(zone, guid, spell4_id) end,
      3_000,
      "#{spell4_id} never landed"
    )
  end

  defp kill(zone, guid), do: Instance.death_admin(zone, guid, :kill)
  defp health(zone, guid), do: CombatCase.player(zone, guid).health

  defp dead?(zone, guid) do
    {:ok, status} = Instance.death_admin(zone, guid, :status)
    status.dead?
  end

  defp aura?(zone, guid, spell4_id) do
    auras = Map.get(CombatCase.zone_state(zone).player_info[guid], :auras) || %{}
    Enum.any?(Map.values(auras), &(&1.spell4_id == spell4_id))
  end

  # -- one cast ------------------------------------------------------------------------------

  defp spell4(id) do
    {:ok, spell4} = Store.get(:spells, id)
    spell4
  end

  defp guids(units), do: Enum.map(units, & &1.guid)

  # The units one cast of `spell4_id` damages, heals or puts an aura of the effect type on, sorted, a unit as often
  # as it is hit: server-made and at the caster itself unless `request` says.
  defp hit(spell4_id, kind, caster, units, request \\ %{}) do
    actions = execute(spell4_id, caster, units, request)

    found =
      case kind do
        :damage -> for {:damage, guid, _, _} <- actions, do: guid
        :heal -> for {:heal, guid, n} when n > 0 <- actions, do: guid
        {:aura, type} -> for {:apply_aura, guid, %{type: ^type}} <- actions, do: guid
      end

    Enum.sort(found)
  end

  defp execute(spell4_id, caster, units, request) do
    request =
      Map.merge(%{spell4_id: spell4_id, target_id: caster.guid, user_initiated: false}, request)

    all = [caster | units]

    world = %{
      units_near: fn _position, _radius -> all end,
      unit: fn guid -> Enum.find(all, &(&1.guid == guid)) end,
      random: fn
        lo, hi when hi <= 103 -> div(lo + hi, 2)
        _lo, hi -> hi
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)
    [{:schedule, ms, id} | _] = for {:schedule, _, _} = s <- actions, do: s
    {_state, done} = Caster.execute(state, id, caster, 1_000 + ms, world)
    done
  end

  defp player(guid, class, position) do
    vitals =
      for v <- [15, 18], {:ok, c} <- [Vital.canonical(v, class)], into: %{}, do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: @exile,
      level: 50,
      health: 50_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 50) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: class,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp creature(guid, position) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: 70_967,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 50,
        health: 100_000,
        max_health: 100_000
      },
      spawn_def: %{faction1: @hostile, faction2: @hostile, entity_type: 0},
      ai: AI.new(position)
    })
    |> Map.put(:hit_radius, 1.0)
  end

  # `distance` m from the caster, `degrees` round from its facing.
  defp at(distance, degrees \\ 0.0),
    do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2 + degrees * :math.pi() / 180, distance)
end
