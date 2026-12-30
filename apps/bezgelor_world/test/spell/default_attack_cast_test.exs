defmodule BezgelorWorld.Spell.DefaultAttackCastTest do
  @moduledoc """
  The Warrior auto-attack (Spell4 55543, Sword Strike) through the Caster: its
  proxy effects are gated by caster prerequisites on the Limited Action Set, and
  two of them name a Spell4Base (dataBits08 = 1) cast at the caster's tier.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster

  @sword_strike 55543
  # Relentless Strikes: Spell4Base 18309, tier 1 = Spell4 32078.
  @relentless_base 18309
  @relentless 32078
  # Menacing Strike: Spell4Base 39339, tier 1 = Spell4 61053.
  @menacing_base 39339
  @menacing 61053

  defp player(action_set) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 3,
      health: 300,
      max_health: 300,
      properties: %{},
      abilities: [@relentless_base, @menacing_base],
      action_set: action_set
    }
  end

  # Cast and execute the auto-attack; return the caster's pending casts after it.
  defp auto_attack(unit) do
    {caster, [_start, {:schedule, _delay, id}]} =
      Caster.cast(Caster.new(), %{spell4_id: @sword_strike}, unit, 0)

    {caster, actions} = Caster.execute(caster, id, unit, 0, %{})
    {Map.values(caster.pending), actions}
  end

  test "with Relentless Strikes on the action set it casts Relentless Strikes" do
    {[proxied], actions} = auto_attack(player([@relentless_base, @menacing_base]))

    assert proxied.spell4.id == @relentless
    assert proxied.root_spell4_id == @sword_strike
    # The proxied cast starts (and is scheduled) right after the auto-attack's SpellGo.
    assert [:server_spell_go, :server_spell_start] = for({:to_all, op, _} <- actions, do: op)
  end

  test "with only Menacing Strike on it, Menacing Strike" do
    {[proxied], _actions} = auto_attack(player([@menacing_base]))
    assert proxied.spell4.id == @menacing
  end

  test "with neither, only the target proxy (398) applies, so the caster casts nothing" do
    {[], actions} = auto_attack(player([]))
    assert [:server_spell_go] = for({:to_all, op, _} <- actions, do: op)
  end

  describe "the swing lands (Relentless Strikes' cone is placed at the caster's facing)" do
    # Yaw 0 faces -z (Telegraph.angle_to); the Yeti-faction creatures are hostile.
    defp creature(n, position) do
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 3,
        health: 250,
        max_health: 250,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true
      }
    end

    defp world(units) do
      %{
        units_near: fn _position, _radius -> units end,
        unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
        random: fn
          95, 103 -> 100
          1, 10_000 -> 9_999
        end
      }
    end

    # Swing at `target` with Relentless Strikes on the action set; the guids the
    # proxied Relentless Strikes (32078) reaches.
    defp swing(target, units) do
      unit = %{player([@relentless_base]) | properties: %{35 => 1_000.0}}
      world = world(units)

      {caster, [_start, {:schedule, _delay, id}]} =
        Caster.cast(Caster.new(), %{spell4_id: @sword_strike, target_id: target.guid}, unit, 0)

      {caster, _go} = Caster.execute(caster, id, unit, 0, world)
      [proxied_id] = Map.keys(caster.pending)
      {_caster, actions} = Caster.execute(caster, proxied_id, unit, 0, world)

      Enum.flat_map(actions, fn
        {:spell_success, @relentless, hit} -> hit
        _ -> []
      end)
    end

    test "the target in front of the player is reached" do
      mob = creature(1, {100.0, 0.0, 98.0})
      assert swing(mob, [mob]) == [mob.guid]
    end

    # The 2026-10-11 services e2e put its Yeti two units to the player's side
    # and waited 60 s for it to hit back: the sword's auto-attack never reached it.
    test "a selected target to the side of the player is outside the cone and isn't reached" do
      mob = creature(1, {102.0, 0.0, 100.0})
      assert swing(mob, [mob]) == []
    end
  end

  describe "pacing (GlobalCooldownEnum 2: a global cooldown channel of its own)" do
    defp press(caster, request, now) do
      {caster, actions} = Caster.cast(caster, request, player([]), now)
      started? = Enum.any?(actions, &match?({:to_all, :server_spell_start, _}, &1))

      # The zone runs a swing at once; until it has run, the next press waits for the builder it may cast.
      swing = if request[:spell4_id] == @sword_strike, do: List.keyfind(actions, :schedule, 0)

      case swing do
        {:schedule, _delay, id} ->
          {caster, _go} = Caster.execute(caster, id, player([]), now, %{})
          {caster, actions, started?}

        nil ->
          {caster, actions, started?}
      end
    end

    test "the held button (resent every ~380 ms) swings once per 1000 ms" do
      attack = %{spell4_id: @sword_strike}
      {c, _a, true} = press(Caster.new(), attack, 0)

      # Resends inside the swing are queued for its end, not cast.
      {c, a, false} = press(c, attack, 380)
      assert [{:schedule_queued, 620, 2}] = a
      {c, [], false} = press(c, attack, 760)

      # At the swing's end the queued press swings, starting the next 1000 ms.
      {c, a} = Caster.cast_queued(c, 2, player([]), 1000)
      assert Enum.any?(a, &match?({:to_all, :server_spell_start, _}, &1))
      assert Caster.global_cooldown_until(c, 2) == 2000
    end

    # (With no builder on the action set and no target the swing casts nothing, so it starts no global cooldown.)
    test "a swing that casts nothing doesn't hold up an ability" do
      {c, _a, true} = press(Caster.new(), %{spell4_id: @sword_strike}, 0)
      assert Caster.global_cooldown_until(c, 0) == nil

      # Relentless Strikes right after the swing starts at once...
      {c, _a, true} = press(c, %{spell4_base_id: @relentless_base}, 100)
      assert Caster.global_cooldown_until(c, 0) == 850

      # ...and at the swing's end its global cooldown is over too.
      {_c, _a, true} = press(c, %{spell4_id: @sword_strike}, 1000)
    end

    test "a default attack queued on the wrong side of a Disarm change is dropped" do
      armed = Map.merge(player([]), %{class: 1, cc_states: []})
      disarmed = %{armed | cc_states: [3]}
      manual = %{spell4_id: @relentless}

      # Sword Strike and Punch use different channels. Moving a stale press
      # across channels could replace a separate queued ability press.
      for {spell4_id, channel, other, pressed_as, cast_as} <- [
            {@sword_strike, 2, 0, armed, disarmed},
            {26_434, 0, 2, disarmed, armed}
          ] do
        attack = %{spell4_id: spell4_id, default_attack: @sword_strike}

        caster = %{
          Caster.new()
          | global_cooldowns: %{channel => 1_000, other => 2_000},
            queued: %{other => manual}
        }

        assert {queued, [{:schedule_queued, 1_000, ^channel}]} =
                 Caster.cast(caster, attack, pressed_as, 0)

        assert {replayed, []} = Caster.cast_queued(queued, channel, cast_as, 1_000)
        assert replayed.pending == %{}
        assert replayed.queued == %{other => manual}
      end
    end
  end

  # The Esper's and the Engineer's default attacks (Psyblade Strike 960, Heavy Shot 40510)
  # have no global cooldown of their own (Spell4 globalCooldownId 0, GlobalCooldownEnum 2):
  # each attack casts the class's builder on the action set (a Proxy row gated by a "this
  # ability is on the Limited Action Set" prerequisite) or, with none there, a fallback hit
  # at the target. Every other class's default attack has a global cooldown id (Sword
  # Strike 1000 ms). Reports 247 and 258: clicking fast fired one builder per click. What
  # the attack casts starts the abilities' global cooldown (channel 0), as in the client, and
  # the next attack waits for it and for the builder's cast bar. (These tests used to look at
  # channel 2, which the attack held in its place.)
  describe "pacing of a default attack without a global cooldown (Esper, Engineer)" do
    @psyblade_strike 960
    @heavy_shot 40510
    # Esper builders: Telekinetic Strike (Spell4Base 19102: tier 1 = 32893, 1250 ms cast,
    # 1000 ms global cooldown) and Psychic Frenzy (21613: 36009, 500 ms cast, 750 ms
    # global cooldown, a three-tap threshold spell).
    @telekinetic_base 19102
    @telekinetic 32893
    @frenzy_base 21613
    @frenzy 36009
    # Engineer builders: Pulse Blast (26468: 42276, 1250 ms multiphase cast, 1250 ms global
    # cooldown) and Flak Cannon (25623: 41426, instant, 1250 ms global cooldown).
    @pulse_blast_base 26468
    @pulse_blast 42276
    @flak_base 25623
    @flak 41426

    defp class_player(action_set) do
      %{player(action_set) | abilities: action_set}
    end

    # A default attack pressed at `now`: whether the attack started, the builder it cast
    # (its Spell4 id, or nil), and the caster after the attack executed. The zone runs
    # the attack's execution (`{:schedule, 0, id}`) as soon as its timer fires.
    defp attack(caster, spell4_id, unit, now) do
      {caster, actions} = Caster.cast(caster, %{spell4_id: spell4_id}, unit, now)

      case for({:schedule, _delay, id} <- actions, do: id) do
        [id] ->
          {caster, _go} = Caster.execute(caster, id, unit, now, %{})
          {caster, true, builder(caster)}

        [] ->
          {caster, false, nil}
      end
    end

    # The newest pending builder cast's Spell4 id (cast ids increase).
    defp builder(caster) do
      case Enum.max_by(caster.pending, fn {id, _cast} -> id end, fn -> nil end) do
        {_id, cast} -> cast.spell4.id
        nil -> nil
      end
    end

    # The queued press, replayed when the channel's hold ends (`{:schedule_queued, ...}`).
    defp replay(caster, unit, now) do
      {caster, actions} = Caster.cast_queued(caster, 2, unit, now)

      case for({:schedule, _delay, id} <- actions, do: id) do
        [id] ->
          {caster, _go} = Caster.execute(caster, id, unit, now, %{})
          {caster, true, builder(caster)}

        [] ->
          {caster, false, nil}
      end
    end

    test "Engineer: two attacks 100 ms apart give one Pulse Blast; the second follows at 1250 ms" do
      unit = class_player([@pulse_blast_base])

      {c, true, @pulse_blast} = attack(Caster.new(), @heavy_shot, unit, 0)
      assert Caster.global_cooldown_until(c, 0) == 1250

      # The click 100 ms later starts nothing: it waits for the hold to end.
      {c, actions} = Caster.cast(c, %{spell4_id: @heavy_shot}, unit, 100)
      assert actions == [{:schedule_queued, 1150, 2}]
      assert map_size(c.pending) == 1

      # At the end of the hold the waiting click attacks.
      {c, true, @pulse_blast} = replay(c, unit, 1250)
      assert Caster.global_cooldown_until(c, 0) == 2500
    end

    test "Engineer: an attack after the interval casts at once" do
      unit = class_player([@pulse_blast_base])
      {c, true, @pulse_blast} = attack(Caster.new(), @heavy_shot, unit, 0)
      {_c, true, @pulse_blast} = attack(c, @heavy_shot, unit, 1250)
    end

    test "Engineer: Flak Cannon (instant) is held for its 1250 ms global cooldown" do
      unit = class_player([@flak_base])
      {c, true, @flak} = attack(Caster.new(), @heavy_shot, unit, 0)
      assert Caster.global_cooldown_until(c, 0) == 1250
      {_c, false, nil} = attack(c, @heavy_shot, unit, 400)
    end

    test "Esper: two attacks 100 ms apart give one Telekinetic Strike; the next at 1250 ms" do
      unit = class_player([@telekinetic_base])

      # Its global cooldown is 1000 ms, its cast bar 1250.
      {c, true, @telekinetic} = attack(Caster.new(), @psyblade_strike, unit, 0)
      assert Caster.global_cooldown_until(c, 0) == 1000

      assert {_c, [{:schedule_queued, 1150, 2}]} =
               Caster.cast(c, %{spell4_id: @psyblade_strike}, unit, 100)

      {c, false, nil} = attack(c, @psyblade_strike, unit, 100)
      assert map_size(c.pending) == 1

      {_c, true, @telekinetic} = replay(c, unit, 1250)
    end

    test "Esper: a fast second click doesn't step Psychic Frenzy's combo early" do
      unit = class_player([@frenzy_base])

      {c, true, @frenzy} = attack(Caster.new(), @psyblade_strike, unit, 0)
      # Its 750 ms global cooldown outlasts its 500 ms cast bar.
      assert Caster.global_cooldown_until(c, 0) == 750

      # No second tap at 100 ms: the threshold window stays at its first step.
      {c, false, nil} = attack(c, @psyblade_strike, unit, 100)
      assert map_size(c.pending) == 1
      assert c.thresholds[@frenzy].index == 0
    end

    # A crafted burst (two attack packets handled before the first attack's execution
    # timer fires) gets one attack too.
    test "a second attack before the first one executed waits for it" do
      unit = class_player([@pulse_blast_base])

      {c, [_start, {:schedule, 0, id}]} =
        Caster.cast(Caster.new(), %{spell4_id: @heavy_shot}, unit, 0)

      {c, actions} = Caster.cast(c, %{spell4_id: @heavy_shot}, unit, 0)
      refute Enum.any?(actions, &match?({:schedule, _, _}, &1))

      {c, _go} = Caster.execute(c, id, unit, 0, %{})
      assert builder(c) == @pulse_blast
      assert Caster.global_cooldown_until(c, 0) == 1250
    end

    # The client resends a held attack on its own timer, and network jitter can bring a
    # resend in a little early: it waits the few milliseconds left, it is never dropped.
    test "a player attacking at the pace, with jitter, is never refused" do
      unit = class_player([@pulse_blast_base])
      {c, true, @pulse_blast} = attack(Caster.new(), @heavy_shot, unit, 0)

      # 40 ms early: queued for the end of the hold, then attacks.
      {c, actions} = Caster.cast(c, %{spell4_id: @heavy_shot}, unit, 1210)
      assert actions == [{:schedule_queued, 40, 2}]
      {c, true, @pulse_blast} = replay(c, unit, 1250)

      # 60 ms late: attacks at once.
      {_c, true, @pulse_blast} = attack(c, @heavy_shot, unit, 2560)
    end

    test "the other classes' default attacks keep their own global cooldown" do
      unit = class_player([@relentless_base])
      {c, true, @relentless} = attack(Caster.new(), @sword_strike, unit, 0)

      # Sword Strike's own 1000 ms. Relentless Strikes' 750 ms are the abilities' (this used to be nil, but
      # the client starts them for a builder a click casts: 0x1405a51a0).
      assert Caster.global_cooldown_until(c, 2) == 1000
      assert Caster.global_cooldown_until(c, 0) == 750
      # (The second swing casts Relentless Strikes' second stage.)
      {_c, true, 32079} = attack(c, @sword_strike, unit, 1000)
    end

    # This test used to assert that channel 0 stays empty. The client starts its one global cooldown for a
    # builder a click casts and refuses every ability inside it (0x1405a51a0, 0x1403b14c0).
    test "an ability pressed after a click's builder waits for its global cooldown" do
      unit = class_player([@telekinetic_base, @relentless_base])
      {c, true, @telekinetic} = attack(Caster.new(), @psyblade_strike, unit, 0)
      assert Caster.global_cooldown_until(c, 0) == 1000

      # (Relentless Strikes stands for any other ability of the global cooldown, a finisher included.)
      {c, actions} = key(c, @relentless_base, unit, 300)
      assert actions == [{:schedule_queued, 700, 0}]
      assert builder(c) == @telekinetic

      {c, _} = Caster.cast_queued(c, 0, unit, 1000)
      assert builder(c) == @relentless
    end
  end

  # The key and the default attack (left click) cast the same builder and step the same chain. Each waited only
  # for its own channel, so with both in use Psychic Frenzy's second blade was cast 50 ms after its first and
  # struck before it. The client has one global cooldown for both.
  describe "keys and clicks share the global cooldown" do
    @punch 26_434

    defp key(caster, base, unit, now), do: Caster.cast(caster, %{spell4_base_id: base}, unit, now)

    defp newest(caster), do: caster.pending |> Map.keys() |> Enum.max(fn -> 0 end)

    # {class, default attack, builder's Spell4Base, its Spell4, global cooldown, what a second press of its key does
    # meanwhile}. A press of the ability whose cast bar still runs is refused as already casting; Psychic
    # Frenzy's is the next blade.
    @builders [
      {"Warrior", 55_543, 18_309, 32_078, 750, :queued},
      {"Engineer", 40_510, 26_468, 42_276, 1250, :refused},
      {"Esper", 960, 21_613, 36_009, 750, :queued},
      {"Medic", 55_533, 38_201, 58_832, 1250, :refused},
      {"Stalker", 55_198, 23_148, 38_765, 1000, :queued},
      {"Spellslinger", 55_665, 27_638, 43_468, 1000, :refused}
    ]

    for {name, attack, base, builder, cooldown, _} <- @builders do
      test "#{name}: a click after the key waits for the global cooldown, then casts the builder" do
        unit = class_player([unquote(base)])
        {c, _} = key(Caster.new(), unquote(base), unit, 0)
        assert builder(c) == unquote(builder)
        first = newest(c)

        {c, actions} = Caster.cast(c, %{spell4_id: unquote(attack)}, unit, 50)

        assert actions == [{:schedule_queued, unquote(cooldown) - 50, 2}],
               "the click did not wait"

        assert newest(c) == first
        # A click that waits has not swung.
        assert Caster.global_cooldown_until(c, 2) == nil

        {c, true, _} = replay(c, unit, unquote(cooldown))
        assert newest(c) > first
        assert Caster.global_cooldown_until(c, 0) > unquote(cooldown)
      end
    end

    for {name, attack, base, builder, cooldown, again} <- @builders do
      test "#{name}: the key after a click waits for the builder's global cooldown" do
        unit = class_player([unquote(base)])
        {c, true, unquote(builder)} = attack(Caster.new(), unquote(attack), unit, 0)

        assert Caster.global_cooldown_until(c, 0) == unquote(cooldown),
               "the click's builder started none"

        first = newest(c)

        {c, actions} = key(c, unquote(base), unit, 50)
        assert newest(c) == first

        {c, _} =
          case unquote(again) do
            :queued ->
              assert actions == [{:schedule_queued, unquote(cooldown) - 50, 0}]
              Caster.cast_queued(c, 0, unit, unquote(cooldown))

            :refused ->
              assert actions == []
              assert c.queued == %{}
              key(c, unquote(base), unit, unquote(cooldown))
          end

        assert newest(c) > first
      end
    end

    test "Esper: with both in use the blades keep 750, 250 and 500 ms" do
      unit = class_player([@frenzy_base])
      {c, _} = key(Caster.new(), @frenzy_base, unit, 0)
      {c, false, nil} = attack(c, @psyblade_strike, unit, 50)
      assert c.thresholds[@frenzy].index == 0

      {c, true, 36_062} = replay(c, unit, 750)
      {c, [{:schedule_queued, 200, 0}]} = key(c, @frenzy_base, unit, 800)
      {c, _} = Caster.cast_queued(c, 0, unit, 1000)
      assert builder(c) == 36_064

      assert {_c, [{:schedule_queued, 400, 2}]} =
               Caster.cast(c, %{spell4_id: @psyblade_strike}, unit, 1100)
    end

    test "Warrior: a click at 380 ms swings at 750, and only then starts its own 1000 ms" do
      unit = class_player([@relentless_base])
      {c, _} = key(Caster.new(), @relentless_base, unit, 0)
      {c, [{:schedule_queued, 370, 2}]} = Caster.cast(c, %{spell4_id: @sword_strike}, unit, 380)
      {c, true, 32_079} = replay(c, unit, 750)
      assert Caster.global_cooldown_until(c, 2) == 1750
      assert Caster.global_cooldown_until(c, 0) == 1500
    end

    test "a waiting click leaves a waiting key press its place, and lets it go first" do
      unit = class_player([@frenzy_base, @telekinetic_base])
      {c, _} = key(Caster.new(), @frenzy_base, unit, 0)
      {c, [{:schedule_queued, 650, 0}]} = key(c, @telekinetic_base, unit, 100)

      {c, [{:schedule_queued, 370, 2}]} =
        Caster.cast(c, %{spell4_id: @psyblade_strike}, unit, 380)

      assert %{0 => %{spell4_base_id: @telekinetic_base}} = c.queued

      # Even when the click's timer fires first. The click then waits out the key's 1250 ms cast.
      {c, actions} = Caster.cast_queued(c, 2, unit, 750)
      assert builder(c) == @telekinetic
      assert {:schedule_queued, 1250, 2} in actions
      assert c.thresholds[@frenzy].index == 0
    end

    test "a click that wakes during a newer cooldown leaves a newer key press its place" do
      unit = class_player([@frenzy_base, @relentless_base])
      {c, _} = key(Caster.new(), @frenzy_base, unit, 0)
      {c, _} = Caster.cast(c, %{spell4_id: @psyblade_strike}, unit, 100)
      # Another ability is cast as the cooldown ends, and a further press waits behind it.
      {c, _} = key(c, @relentless_base, unit, 750)
      {c, [{:schedule_queued, 700, 0}]} = key(c, @frenzy_base, unit, 800)

      {c, [{:schedule_queued, 699, 2}]} = Caster.cast_queued(c, 2, unit, 801)

      assert %{0 => %{spell4_base_id: @frenzy_base}, 2 => %{spell4_id: @psyblade_strike}} =
               c.queued
    end

    test "an unarmed punch, which shares the abilities' channel, doesn't take a key press's place" do
      unit = class_player([@frenzy_base, @telekinetic_base])
      {c, _} = key(Caster.new(), @frenzy_base, unit, 0)
      {c, _} = key(c, @telekinetic_base, unit, 100)
      {c, [{:schedule_queued, 370, :attack}]} = Caster.cast(c, %{spell4_id: @punch}, unit, 380)

      assert %{0 => %{spell4_base_id: @telekinetic_base}, :attack => %{spell4_id: @punch}} =
               c.queued
    end

    test "a waiting click doesn't stop the repeats of a held key" do
      unit = class_player([@relentless_base])
      {c, _} = key(Caster.new(), @relentless_base, unit, 0)
      {c, _} = Caster.cast(c, %{spell4_id: @sword_strike}, unit, 380)
      refute Caster.held_repeat_waits?(c, @relentless_base, 400)
    end

    # Relentless Strikes' key held down until `released` (the zone repeats it every 100 ms) with Sword Strike clicked
    # at `clicks`: when the swings start. The timers the caster asks for fire on time.
    defp swings_beside_held_key(clicks, released) do
      unit = class_player([@relentless_base])
      repeat = %{spell4_base_id: @relentless_base, held_resend: true}

      {_caster, _wakes, swings} =
        Enum.reduce(0..(released + 4_000)//10, {Caster.new(), %{}, []}, fn now, state ->
          {due, _later} = Map.split_with(elem(state, 1), fn {_slot, at} -> at <= now end)

          state =
            Enum.reduce(Map.keys(due), state, fn slot, {caster, wakes, swings} ->
              caster
              |> Caster.cast_queued(slot, unit, now)
              |> run_swing({Map.delete(wakes, slot), swings}, unit, now)
            end)

          {caster, wakes, swings} = state

          caster =
            if now == released,
              do: Caster.drop_held_resends(caster, @relentless_base),
              else: caster

          held? = now < released and rem(now, 100) == 0

          state =
            if held? and not Caster.held_repeat_waits?(caster, @relentless_base, now),
              do:
                caster |> Caster.cast(repeat, unit, now) |> run_swing({wakes, swings}, unit, now),
              else: {caster, wakes, swings}

          {caster, wakes, swings} = state

          if now in clicks,
            do:
              caster
              |> Caster.cast(%{spell4_id: @sword_strike}, unit, now)
              |> run_swing({wakes, swings}, unit, now),
            else: state
        end)

      Enum.reverse(swings)
    end

    # Keep the wake-ups asked for, and execute a swing that started.
    defp run_swing({caster, actions}, {wakes, swings}, unit, now) do
      wakes = for {:schedule_queued, ms, slot} <- actions, into: wakes, do: {slot, now + ms}

      swing =
        Enum.find_value(actions, fn
          {:schedule, _ms, id} ->
            if match?(%{spell4: %{id: @sword_strike}}, caster.pending[id]), do: id

          _ ->
            nil
        end)

      if swing do
        {caster, _go} = Caster.execute(caster, swing, unit, now, %{})
        {caster, wakes, [now | swings]}
      else
        {caster, wakes, swings}
      end
    end

    test "one click beside a held key is forgotten, not swung when the key is let go" do
      assert swings_beside_held_key([100], 5_000) == []
    end

    test "clicks that keep coming beside a held key swing once the key is let go" do
      # The last click comes at 4,660, 340 ms before the key is let go.
      assert [first | _] = swings_beside_held_key(Enum.take_every(100..4_700, 380), 5_000)
      assert first in 5_000..5_750
    end

    test "a click that waits out one cooldown is not too old" do
      unit = class_player([@telekinetic_base])
      {c, _} = key(Caster.new(), @telekinetic_base, unit, 0)
      {c, _} = Caster.cast(c, %{spell4_id: @psyblade_strike}, unit, 10)
      assert {_c, true, @telekinetic} = replay(c, unit, 1_400)
    end

    # Two packets in one read: the click's builder starts with its execution, a moment after the click.
    test "a key press handled before the click has executed waits for its builder" do
      unit = class_player([@frenzy_base])
      {c, actions} = Caster.cast(Caster.new(), %{spell4_id: @psyblade_strike}, unit, 0)
      {:schedule, 0, id} = List.keyfind(actions, :schedule, 0)
      {c, [{:schedule_queued, 0, 0}]} = key(c, @frenzy_base, unit, 0)

      {c, _go} = Caster.execute(c, id, unit, 0, %{})
      {c, [{:schedule_queued, 750, 0}]} = Caster.cast_queued(c, 0, unit, 0)
      assert c.thresholds[@frenzy].index == 0
    end

    test "after an interrupted cast a click waits for the global cooldown only, not for the bar" do
      unit = class_player([@telekinetic_base])
      {c, _} = key(Caster.new(), @telekinetic_base, unit, 0)
      {c, _} = Caster.interrupt(c, Caster.cast_results().spell_cancelled, unit.guid)
      assert c.pending == %{}

      assert {_c, [{:schedule_queued, 600, 2}]} =
               Caster.cast(c, %{spell4_id: @psyblade_strike}, unit, 400)
    end

    test "without a builder the hit at the target starts the global cooldown" do
      unit = class_player([])
      target = creature(1, {100.0, 0.0, 98.0})

      {c, actions} =
        Caster.cast(Caster.new(), %{spell4_id: @heavy_shot, target_id: target.guid}, unit, 0)

      {:schedule, 0, id} = List.keyfind(actions, :schedule, 0)
      {c, _go} = Caster.execute(c, id, unit, 0, world([target]))

      assert builder(c) == 55_048
      assert Caster.global_cooldown_until(c, 0) == 1250
    end
  end
end
