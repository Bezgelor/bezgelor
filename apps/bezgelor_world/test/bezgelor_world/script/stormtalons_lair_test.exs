defmodule BezgelorWorld.Script.StormtalonsLairTest do
  @moduledoc """
  Stormtalon's Lair in a real zone instance of world 382 (normal): the map
  script, the encounter modules and their JSON blocks, public event 145. The
  bosses are driven with damage and real crowd control (Warrior Kick) rather
  than waiting for their rotations; every packet the fake players receive is
  checked by the client oracle when it is available.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [cast: 4]
  import Bitwise

  alias BezgelorWorld.Script.{Context, Encounter, Registry}
  alias BezgelorWorld.Scripts.StormtalonsLair
  alias BezgelorWorld.Scripts.StormtalonsLair.{Aethros, BladeWind}
  alias BezgelorWorld.Zone.CreatureCombat

  @world 382
  @blade_wind 17_160
  @aethros 17_166
  @stormtalon 17_163
  @channeler 17_173
  @gust 17_316
  @wisp 36_598
  @kick 38_017
  @bound [
    17_160,
    33_405,
    17_166,
    32_703,
    17_163,
    33_406,
    24_474,
    34_711,
    33_361,
    33_362,
    17_173,
    34_702,
    36_598,
    67_379,
    17_316,
    34_707,
    31_592,
    34_712,
    36_707
  ]

  defp start_lair(opts \\ []) do
    creature_bindings =
      for id <- @bound, {m, a} <- Registry.lookup(:creature, id), do: {:creature, [id], m, a}

    map =
      {:map, [@world], StormtalonsLair, %{miniboss: Keyword.get(opts, :miniboss, :breeze_binder)}}

    start_zone(
      world_id: @world,
      instance_id: 900_000 + System.unique_integer([:positive]),
      instance: %{
        kind: :dungeon,
        difficulty: Keyword.get(opts, :difficulty, 0),
        owner: {:solo, 1}
      },
      scripts: [map | creature_bindings]
    )
  end

  defp alive(zone, id, position \\ {0.0, 0.0, 150.0}) do
    zone |> creatures_of(id, position, 2_000.0) |> Enum.filter(&(&1.ai.state != :dead))
  end

  defp one!(zone, id) do
    [c] = eventually(fn -> match(alive(zone, id)) end, 3_000) || flunk("no live #{id}")
    c
  end

  defp match([_ | _] = list), do: list
  defp match(_), do: nil

  defp health_to(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    {:ok, _, _} = damage(zone, guid, player, c.entity.health - target)
  end

  defp kill(zone, guid, player) do
    c = Instance.get_creature(zone, guid)
    damage(zone, guid, player, c.entity.health + 10)
  end

  defp state_of(zone, guid) do
    id =
      Enum.find(
        script_list(zone),
        &(&1.owner == guid and &1.module != BezgelorWorld.Scripts.StormtalonsLair.Channeler)
      ).id

    {:ok, state} = Instance.scripts(zone, {:state, id})
    state
  end

  defp objective(zone, id) do
    case public_events(zone)[145] do
      %{objective_states: states} -> Enum.find_value(states, &(&1.id == id && &1.status))
      _ -> nil
    end
  end

  defp flags(zone, guid), do: Map.get(Instance.get_creature(zone, guid), :script_flags, %{})

  defp auras(zone, guid),
    do:
      Instance.get_creature(zone, guid)
      |> Map.get(:auras, %{})
      |> Map.values()
      |> Enum.map(& &1.spell4_id)

  defp warrior(zone, n, position),
    do:
      enter(zone, connection(),
        id: 7_800 + n,
        position: position,
        login: false,
        character: [level: 20, class: 1]
      )

  # A warrior who outlasts the boss's swings: at the retail damage scale Blade-Wind's auto attack (38818) hits a
  # level 20 player for about 1,900, which fells the 1,000-health default at once, and the wipe ends the fight the
  # test is looking at. (The health is set after entering: entering sets it from the character.)
  defp sturdy_warrior(zone, n, position) do
    guid = warrior(zone, n, position)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1_000_000, max_health: 1_000_000})
    guid
  end

  test "the data: encounter modules and tuning bound to both difficulties, event 145 defined" do
    assert [{BladeWind, %{tuning: %{"normal" => %{health: 117_590}}}}] =
             Registry.lookup(:creature, 17_160)

    assert [{BladeWind, _}] = Registry.lookup(:creature, 33_405)
    assert [{Aethros, _}] = Registry.lookup(:creature, 32_703)

    assert [{Encounter, %{name: "Arcanist Breeze-Binder" <> _}}] =
             Registry.lookup(:creature, 24_474)

    definition = BezgelorWorld.PublicEvent.Definitions.get(145)
    assert definition.medal == :points
    assert definition.scope == :instance
    assert 842 in definition.hold_unless_failed
  end

  test "an instance loads: event 145 runs, one miniboss, doors, no Stormtalon yet, Blade-Wind at his tuned health" do
    zone = start_lair(miniboss: :drift_catcher)
    _player = warrior(zone, 1, {15.8, 8.9, -5.3})

    assert eventually(fn -> match?(%{145 => %{status: :active}}, public_events(zone)) end, 3_000)
    assert objective(zone, 539) == :active
    assert objective(zone, 3201) == :active
    assert objective(zone, 842) == :active

    assert [_] = alive(zone, 33_361)
    assert alive(zone, 24_474) == []
    assert alive(zone, @stormtalon) == []
    for door <- [35_180, 36_078, 36_079, 40_735], do: assert([_] = alive(zone, door))

    blade_wind = one!(zone, @blade_wind)
    assert blade_wind.entity.max_health == 117_590
    for c <- alive(zone, @channeler), do: assert(flags(zone, c.entity.guid)[:invulnerable])
  end

  test "Blade-Wind: barrier at 60%, strikes break Channeler barriers, wisps, phase 3, the door and the miniboss" do
    zone = start_lair()
    player = warrior(zone, 1, {-80.0, -11.5, 123.0})
    bw = one!(zone, @blade_wind).entity.guid

    {:ok, :damaged, _} = damage(zone, bw, player, 1)
    assert eventually(fn -> state_of(zone, bw).phase == 1 end, 2_000)

    health_to(zone, bw, player, 59)
    assert state_of(zone, bw).phase == 2
    assert flags(zone, bw)[:invulnerable]
    assert_action(zone, {:cast, :self, 36_601, _})

    channelers = alive(zone, @channeler)
    assert length(channelers) == 4
    # Static Field on him for phase 2; Shock's damage tier (Prerequisite type 76) reads the
    # Channelers alive from his counter 13638.
    assert eventually(fn -> 40_598 in auras(zone, bw) end, 1_000)
    assert eventually(fn -> flags(zone, bw)[:counters] == %{13_638 => 4} end, 1_000)

    for {c, n} <- Enum.with_index(channelers, 1) do
      guid = c.entity.guid
      # Players see the barrier: Sonic Barrier 26613 on the Channeler, cast as phase 2 began.
      assert eventually(fn -> 26_613 in auras(zone, guid) end, 1_000)

      # A strike lands on the Channeler: its barrier drops for 8.5 s, and the opening (63171) shows.
      trigger(zone, "Blade-Wind the Invoker", :on_timer, [:strike_land, c.entity.position])
      assert eventually(fn -> not Map.get(flags(zone, guid), :invulnerable, false) end, 1_000)

      assert eventually(
               fn ->
                 a = auras(zone, guid)
                 63_171 in a and 26_613 not in a
               end,
               1_000
             )

      if n == 1 do
        # The opening ends: the barrier is back; the next strike opens it again.
        %{id: id} =
          Enum.find(
            script_list(zone),
            &(&1.owner == guid and &1.module == BezgelorWorld.Scripts.StormtalonsLair.Channeler)
          )

        Instance.scripts(zone, {:trigger, id, :on_timer, [:barrier, nil]})

        assert eventually(
                 fn -> 26_613 in auras(zone, guid) and flags(zone, guid)[:invulnerable] end,
                 1_000
               )

        trigger(zone, "Blade-Wind the Invoker", :on_timer, [:strike_land, c.entity.position])

        assert eventually(
                 fn ->
                   26_613 not in auras(zone, guid) and not flags(zone, guid)[:invulnerable]
                 end,
                 1_000
               )
      end

      {:ok, :killed, _} = kill(zone, guid, player)
      assert eventually(fn -> state_of(zone, bw).down == n end, 2_000)

      if n < 4,
        do: assert(eventually(fn -> flags(zone, bw)[:counters] == %{13_638 => 4 - n} end, 1_000))
    end

    # 2 + 5 + 1 + 1 wisps (reference counts).
    assert eventually(fn -> length(alive(zone, @wisp)) == 9 end, 2_000)
    assert state_of(zone, bw).phase == 3
    refute flags(zone, bw)[:invulnerable]
    assert eventually(fn -> 40_598 not in auras(zone, bw) end, 1_000)

    {:ok, :killed, _} = kill(zone, bw, player)

    assert eventually(
             fn ->
               Instance.get_creature(zone, hd(alive(zone, 35_180)).entity.guid)[:door_open]
             end,
             2_000
           )

    assert eventually(fn -> objective(zone, 556) == :active end, 2_000)
    assert eventually(fn -> objective(zone, 312) == :succeeded end, 2_000)
  end

  # The Stone Walls (35180, 40735, 36078, 36079) have no model (Creature2DisplayInfo 21780): each is a door unit
  # that stands in for a wall the client draws itself, the four PRP_Walls_Generic_BossIndicator_Hexagon_001 props
  # of the lair's layout (STR_Micro_Earthrender_000_DGN_Stormtalon, dressing 3, placed as prop 49347). Unbound,
  # the client keeps every one of those walls shut whatever the unit says: Blade-Wind's way on never opened.
  @walls %{
    35_180 => {5485 <<< 32 ||| 49_347, {-120.61, 5.82, 103.98}},
    40_735 => {5513 <<< 32 ||| 49_347, {-137.84, -21.11, 216.9}},
    36_078 => {5508 <<< 32 ||| 49_347, {26.25, -40.86, 177.72}},
    36_079 => {5507 <<< 32 ||| 49_347, {102.27, 0.54, 305.33}}
  }

  test "the Stone Walls stand on the map's boss walls; a one-hit kill of Blade-Wind opens his" do
    zone = start_lair()
    player = warrior(zone, 1, {-80.0, -11.5, 123.0})

    for {door, {prop, {x, y, z}}} <- @walls do
      assert [unit] = alive(zone, door)
      create = BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(unit)
      assert create.entity_type == BezgelorProtocol.Packets.World.ServerEntityCreate.door_type()
      assert {door, create.active_prop_id} == {door, prop}
      assert Context.distance(unit.entity.position, {x, y, z}) < 0.1
    end

    door_open? = fn id ->
      Instance.get_creature(zone, hd(alive(zone, id)).entity.guid)[:door_open] == true
    end

    refute door_open?.(35_180)
    assert door_open?.(40_735)

    # The wall at the top of the ramp (prop 5507) is the way into Stormtalon's arena: shut, nobody could reach the
    # volume that summons him (owner on vm1, build f2ddf45c61: "an invisible wall before the last boss").
    assert door_open?.(36_079)

    # `/c script damage 100` from full health: he dies before any phase.
    bw = one!(zone, @blade_wind).entity.guid
    {:ok, :killed, _} = kill(zone, bw, player)
    assert eventually(fn -> door_open?.(35_180) end, 2_000)
    refute door_open?.(36_078)
  end

  # A wipe in phase 2 with a Channeler struck just before it: the Channeler still dies after the reset
  # (its 8.5 s barrier window outlives the wipe). The room must come back whole: four Channelers at
  # their posts, all behind their barrier, and Blade-Wind's count of dead Channelers at 0.
  test "a wipe in phase 2 resets the Channelers, even one that dies after the reset" do
    zone = start_lair()
    player = warrior(zone, 1, {-80.0, -11.5, 123.0})
    bw = one!(zone, @blade_wind).entity.guid

    {:ok, :damaged, _} = damage(zone, bw, player, 1)
    health_to(zone, bw, player, 59)
    assert state_of(zone, bw).phase == 2

    [first, second | _] = alive(zone, @channeler)
    trigger(zone, "Blade-Wind the Invoker", :on_timer, [:strike_land, first.entity.position])

    assert eventually(
             fn -> not Map.get(flags(zone, first.entity.guid), :invulnerable, false) end,
             1_000
           )

    {:ok, :killed, _} = kill(zone, first.entity.guid, player)
    assert eventually(fn -> state_of(zone, bw).down == 1 end, 2_000)

    # The second is struck, then the group wipes, then the second dies.
    trigger(zone, "Blade-Wind the Invoker", :on_timer, [:strike_land, second.entity.position])

    assert eventually(
             fn -> not Map.get(flags(zone, second.entity.guid), :invulnerable, false) end,
             1_000
           )

    trigger(zone, "Blade-Wind the Invoker", :on_evade, [])
    assert eventually(fn -> state_of(zone, bw).phase == nil end, 2_000)

    # Whichever lands first: the reset's barrier (the hit is refused) or the hit (it dies after the reset).
    _ = kill(zone, second.entity.guid, player)
    # A death signal from the fight that reaches him after the reset does not count.
    trigger(zone, "Blade-Wind the Invoker", :on_signal, [:channeler_down, second.entity.guid])

    assert eventually(fn -> length(alive(zone, @channeler)) == 4 end, 3_000)
    assert eventually(fn -> state_of(zone, bw).down == 0 end, 2_000)

    assert eventually(
             fn ->
               Enum.all?(alive(zone, @channeler), &flags(zone, &1.entity.guid)[:invulnerable])
             end,
             2_000
           )

    assert alive(zone, @wisp) == []
  end

  # Did the kill of `guid` give its killer experience?
  defp pays?(zone, player, guid) do
    packets_so_far(zone, player)
    {:ok, :killed, _} = kill(zone, guid, player)
    Enum.any?(packets_so_far(zone, player), &match?({:server_experience_gained, _}, &1))
  end

  # The first `how_many` Channelers that live, each struck and killed: which gave experience.
  defp channelers_paid(zone, player, how_many) do
    for c <- zone |> alive(@channeler) |> Enum.take(how_many) do
      barrier_up(zone, c.entity.guid)
      trigger(zone, "Blade-Wind the Invoker", :on_timer, [:strike_land, c.entity.position])

      assert eventually(
               fn -> not Map.get(flags(zone, c.entity.guid), :invulnerable, false) end,
               1_000
             )

      pays?(zone, player, c.entity.guid)
    end
  end

  # Phase 2 raises each Channeler's barrier by a signal: a strike sent before it has come would be undone by it.
  defp barrier_up(zone, guid),
    do: assert(eventually(fn -> 26_613 in auras(zone, guid) end, 2_000), "no barrier")

  test "Blade-Wind: the four Channelers of the room give experience, those that fill their posts after a wipe give none" do
    zone = start_lair()
    player = warrior(zone, 1, {-80.0, -11.5, 123.0})
    bw = one!(zone, @blade_wind).entity.guid

    fight = fn how_many ->
      {:ok, :damaged, _} = damage(zone, bw, player, 1)
      health_to(zone, bw, player, 59)
      assert eventually(fn -> state_of(zone, bw).phase == 2 end, 2_000)
      channelers_paid(zone, player, how_many)
    end

    assert fight.(2) == [true, true]

    # A wipe as players see it: nobody is left near him, so he gives up, is whole again and fills the posts.
    wipe = fn ->
      Instance.player_moved(zone, player, {-80.0, -11.5, 2_123.0}, {0.0, 0.0, 0.0})

      whole? =
        &(&1.ai.state not in [:combat, :evade] and &1.entity.health == &1.entity.max_health)

      assert eventually(fn -> whole?.(Instance.get_creature(zone, bw)) end, 5_000), "he fights on"
      assert eventually(fn -> length(alive(zone, @channeler)) == 4 end, 3_000), "empty posts"
      Instance.player_moved(zone, player, {-80.0, -11.5, 123.0}, {0.0, 0.0, 0.0})
    end

    wipe.()
    # Two that stand here from the start and two that filled a post again.
    assert Enum.sort(fight.(4)) == [false, false, true, true]
    wipe.()
    assert fight.(4) == [false, false, false, false]
    assert pays?(zone, player, bw)
  end

  # Fails if the wipe restores only the invulnerable flag: the struck Channeler would keep showing
  # the opening (63171) and no Sonic Barrier (26613) for the rest of its 8.5 s.
  test "a wipe puts a struck Channeler's barrier aura back and takes its opening away" do
    zone = start_lair()
    player = sturdy_warrior(zone, 1, {-80.0, -11.5, 123.0})
    bw = one!(zone, @blade_wind).entity.guid

    {:ok, :damaged, _} = damage(zone, bw, player, 1)
    health_to(zone, bw, player, 59)
    assert state_of(zone, bw).phase == 2

    [c | _] = alive(zone, @channeler)
    guid = c.entity.guid
    barrier_up(zone, guid)
    trigger(zone, "Blade-Wind the Invoker", :on_timer, [:strike_land, c.entity.position])

    assert eventually(
             fn -> 63_171 in auras(zone, guid) and 26_613 not in auras(zone, guid) end,
             1_000
           )

    trigger(zone, "Blade-Wind the Invoker", :on_evade, [])

    assert eventually(
             fn -> 26_613 in auras(zone, guid) and 63_171 not in auras(zone, guid) end,
             2_000
           )

    assert flags(zone, guid)[:invulnerable]
  end

  test "Normal bosses and minibosses retain client damage-dealt multipliers" do
    for id <- [@blade_wind, @aethros, @stormtalon, 24_474, 33_361] do
      [{_, spec}] = Registry.lookup(:creature, id)
      assert is_nil(get_in(spec, [:tuning, "normal", :damage_scale])), "damage override on #{id}"
    end

    zone = start_lair()
    bw = one!(zone, @blade_wind)
    default = BezgelorWorld.CreatureProperties.properties(@blade_wind, bw.entity.level)

    for p <- [141, 142, 143],
        do:
          assert_in_delta(
            BezgelorWorld.Spell.Unit.from_creature(bw).properties[p],
            default[p],
            0.001
          )
  end

  test "a strike that misses the Channelers in phase 2 loses Stormchaser" do
    zone = start_lair()
    player = warrior(zone, 1, {-80.0, -11.5, 123.0})
    bw = one!(zone, @blade_wind).entity.guid
    {:ok, :damaged, _} = damage(zone, bw, player, 1)
    health_to(zone, bw, player, 59)

    trigger(zone, "Blade-Wind the Invoker", :on_timer, [:strike_land, {-60.0, -11.5, 160.0}])
    assert eventually(fn -> objective(zone, 2380) == :failed end, 2_000)
  end

  # Lightning Strike (38751): its circle follows the player for the 2 s cast, then the strike is dropped where the
  # player then stands (proxies 39935 / 63331, cast 1.5 s, at the target); the Channeler's barrier breaks when the
  # dropped strike lands on it ([DU]: "the circle will stop follow you and will be dropped at your last position").
  defp lightning_strike(zone, player, from, to) do
    # (The action log keeps the last 100 actions: look for one logged since the trigger.)
    since = System.system_time(:millisecond)
    strike? = &(&1.at >= since and match?({:cast, :self, 38_751, _}, &1.action))
    cast? = fn -> Enum.any?(Instance.scripts(zone, :log), strike?) end
    Instance.player_moved(zone, player, from, {0.0, 0.0, 0.0})
    trigger(zone, "Blade-Wind the Invoker", :on_timer, [{:ability, 0}, nil])
    assert eventually(cast?, 12_000)
    Instance.player_moved(zone, player, to, {0.0, 0.0, 0.0})
  end

  defp phase_two(zone, player) do
    bw = one!(zone, @blade_wind).entity.guid
    {:ok, :damaged, _} = damage(zone, bw, player, 1)
    assert eventually(fn -> state_of(zone, bw).phase == 1 end, 2_000)
    health_to(zone, bw, player, 59)
    assert state_of(zone, bw).phase == 2
    channelers = alive(zone, @channeler)

    for c <- channelers,
        do: assert(eventually(fn -> 26_613 in auras(zone, c.entity.guid) end, 1_000))

    # His rotation's own casts (timers of 5 s and more) wait; the strike's shorter steps run.
    %{id: id} = Enum.find(script_list(zone), &(&1.owner == bw and &1.module == BladeWind))
    hold_timers(zone, id, 5_000)
    channelers
  end

  test "Lightning Strike breaks the barrier of the Channeler it is dropped on, not of one it started on" do
    zone = start_lair()
    centre = {-80.0, -11.5, 123.0}
    player = sturdy_warrior(zone, 1, centre)
    [first, second | _] = phase_two(zone, player)

    # Cast with the player in the middle of the room; they walk onto a Channeler before the circle is dropped.
    lightning_strike(zone, player, centre, first.entity.position)

    assert eventually(
             fn -> not Map.get(flags(zone, first.entity.guid), :invulnerable, false) end,
             5_000
           )

    # Cast with the player on a Channeler; they walk off before the circle is dropped: the strike misses.
    lightning_strike(zone, player, second.entity.position, centre)
    assert eventually(fn -> objective(zone, 2380) == :failed end, 5_000)
    assert flags(zone, second.entity.guid)[:invulnerable]
    assert 26_613 in auras(zone, second.entity.guid)
  end

  test "who fights only the Channelers that stood here before the pull takes part in Blade-Wind's fight" do
    zone = start_lair()
    centre = {-80.0, -11.5, 123.0}
    [player, other] = for n <- 1..2, do: sturdy_warrior(zone, n, centre)
    [channeler | _] = phase_two(zone, player)
    guid = channeler.entity.guid
    trigger(zone, "Blade-Wind the Invoker", :on_timer, [:strike_land, channeler.entity.position])
    assert eventually(fn -> not Map.get(flags(zone, guid), :invulnerable, false) end, 1_000)
    part? = fn -> CreatureCombat.shared_fight?(one!(zone, @blade_wind), other) end
    refute part?.()
    {:ok, :damaged, _} = damage(zone, guid, other, 1)
    assert part?.()
    assert script_errors(zone) == []
  end

  # Lightning Strike (38751) proxies 63331 at its player, whose circle proxies the opening 63171 ("Static Barrier -
  # MOO", CCStateSet 9 for 8.5 s, targetFlags 2) at each unit it hits. The opening is for the units under the strike,
  # never Blade-Wind: on him it held his rotation for 8.5 s after every strike.
  test "Lightning Strike's opening lands under the strike, not on Blade-Wind, and his rotation goes on" do
    zone = start_lair()
    [post | _] = BladeWind.posts()
    player = sturdy_warrior(zone, 1, post)
    bw = one!(zone, @blade_wind).entity.guid
    {:ok, :damaged, _} = damage(zone, bw, player, 1)
    assert eventually(fn -> state_of(zone, bw).phase == 1 end, 2_000)
    %{id: id} = Enum.find(script_list(zone), &(&1.owner == bw and &1.module == BladeWind))
    hold_timers(zone, id, 5_000)

    strike = fn ->
      since = System.system_time(:millisecond)
      trigger(zone, "Blade-Wind the Invoker", :on_timer, [{:ability, 0}, nil])

      eventually(
        fn ->
          Enum.any?(
            Instance.scripts(zone, :log),
            &(&1.at >= since and match?({:cast, :self, 38_751, _}, &1.action))
          )
        end,
        3_000
      )
    end

    assert strike.()
    # The 2 s cast and the proxies' 1.5 s casts.
    Process.sleep(4_000)
    refute eventually(fn -> 63_171 in auras(zone, bw) end, 1_000)
    assert strike.(), "Blade-Wind's next Lightning Strike did not start within 3 s"
  end

  test "Aethros's Thunderbolt: none before the first Gusts, 10 s after each Gust phase, then about every 32 s (retail logs)" do
    doc = BezgelorData.Instances.for_world(382)
    aethros = Enum.find(doc["encounters"], &(&1["id"] == "aethros"))
    bolt = Enum.find(aethros["script"]["encounter"]["abilities"], &(&1["name"] == "Thunderbolt"))
    assert %{"phases" => [3, 5], "first_ms" => 10_000, "every_ms" => 32_000} = bolt
  end

  test "Aethros: Air Shift and Gusts, Tempest broken by interrupts, the second cycle's twisters, his death opens the way" do
    zone = start_lair()
    {ax, ay, az} = aethros_at = {-52.71, -48.69, 220.79}
    players = for n <- 1..6, do: warrior(zone, n, {ax - 2.0 - n * 0.3, ay, az})
    [p1 | _] = players
    {first, second} = Enum.split(players, 3)
    a = one!(zone, @aethros).entity.guid

    {:ok, :damaged, _} = damage(zone, a, p1, 1)
    health_to(zone, a, p1, 74)
    assert state_of(zone, a).stage == :gusts
    assert flags(zone, a)[:invulnerable]
    assert eventually(fn -> length(alive(zone, @gust, aethros_at)) == 3 end, 2_000)
    assert eventually(fn -> objective(zone, 2487) == :active end, 2_000)

    for g <- alive(zone, @gust, aethros_at), do: {:ok, :killed, _} = kill(zone, g.entity.guid, p1)
    assert eventually(fn -> state_of(zone, a).stage == :tempest end, 2_000)
    assert_action(zone, {:cast, :self, 39_682, _})
    assert_action(zone, {:push, _, _})

    # Three Kicks: two take his interrupt armor (2), the third interrupts.
    interrupt(zone, first, a)
    assert eventually(fn -> state_of(zone, a).stage == :fight end, 3_000)
    assert state_of(zone, a).phase == 3

    # 35% (retail logs; not 25%): the second cycle, then the twisters.
    health_to(zone, a, p1, 40)
    assert state_of(zone, a).stage == :fight
    health_to(zone, a, p1, 34)
    assert state_of(zone, a).stage == :gusts
    gusts = eventually(fn -> match(alive(zone, @gust, aethros_at)) end, 2_000)
    for g <- gusts, do: {:ok, :killed, _} = kill(zone, g.entity.guid, p1)
    assert eventually(fn -> state_of(zone, a).stage == :tempest end, 2_000)
    # (Kick's cooldown: the other three.)
    interrupt(zone, second, a)
    assert eventually(fn -> state_of(zone, a).phase == 5 end, 3_000)
    assert eventually(fn -> length(alive(zone, 31_592, aethros_at)) == 2 end, 2_000)

    before_his_death = mark_packets(zone, p1)
    {:ok, :killed, _} = kill(zone, a, p1)
    assert eventually(fn -> alive(zone, 31_592, aethros_at) == [] end, 2_000)
    assert eventually(fn -> objective(zone, 313) == :succeeded end, 2_000)
    assert script_state(zone, "StormtalonsLair").aethros_dead

    # The Gusts give experience: six of them, in two Air Shifts. (Read last: Tempest would not wait for the test.)
    assert Enum.count(
             packets_before(before_his_death),
             &match?({:server_experience_gained, _}, &1)
           ) == 6
  end

  # Stormtalon's Thunder Call: `:timer` fires the "Thunder Call / Static Wave"
  # ability (2 in the JSON; a boss in the middle of a cast puts it off, so until the
  # call starts); otherwise its signal (after an interrupt the MoO stuns him for
  # the rest of the channel, and the timer would wait that out).
  defp thunder_call(zone, st, how \\ :signal) do
    fire =
      if how == :timer,
        do: fn -> trigger(zone, "Stormtalon", :on_timer, [{:ability, 2}, nil]) end,
        else: fn -> trigger(zone, "Stormtalon", :on_signal, ["static_wave", nil]) end

    assert eventually(fn -> fire.() && state_of(zone, st).wave != false end, 3_000)
  end

  defp interrupt(zone, players, boss) do
    {bx, by, bz} = Instance.get_creature(zone, boss).entity.position
    offset = BezgelorWorld.CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 2.5)

    for p <- players do
      {ox, _, oz} = offset
      Instance.player_moved(zone, p, {bx - ox, by, bz - oz}, {0.0, 0.0, 0.0})
    end

    Process.sleep(100)
    for p <- players, do: cast(zone, p, @kick, boss)
  end

  test "Aethros's Tempest pulls the group in, but not a player in Void Slip's Void (GitHub #1039)" do
    zone = start_lair()
    {ax, ay, az} = {-52.71, -48.69, 220.79}
    [p1, slipped] = for n <- 1..2, do: warrior(zone, n, {ax - 3.0 - n, ay, az})
    a = one!(zone, @aethros).entity.guid
    {:ok, :damaged, _} = damage(zone, a, p1, 1)
    health_to(zone, a, p1, 74)
    assert_action(zone, {:cast, :self, 26_621, _}, 2_000)
    assert eventually(fn -> state_of(zone, a).stage == :gusts end, 4_000)
    gusts = eventually(fn -> match(alive(zone, @gust, {ax, ay, az})) end, 2_000)
    assert gusts, "no Gusts after Air Shift"

    in_the_void? = slip_into_void(zone, slipped)
    for g <- gusts, do: kill(zone, g.entity.guid, p1)
    assert eventually(fn -> state_of(zone, a).stage == :tempest end, 2_000)
    assert in_the_void?.()
    assert for({_, {:push, guid, _}} <- actions(zone), do: guid) == [p1]
    assert script_errors(zone) == []
  end

  # A Gust pulled farther than an ordinary creature's 40 m ran home and healed, and Aethros stayed unhurtable until somebody fetched it.
  for {name, difficulty, boss, gust} <- [
        {"normal", 0, 17_166, 17_316},
        {"veteran", 1, 32_703, 34_707}
      ] do
    test "a Gust of Aethros pulled 45 m keeps fighting (#{name}); a wipe takes the Gusts away and he can be hurt again" do
      {boss, gust} = {unquote(boss), unquote(gust)}
      zone = start_lair(difficulty: unquote(difficulty))
      {ax, ay, az} = aethros_at = {-52.71, -48.69, 220.79}
      player = sturdy_warrior(zone, 1, {ax - 3.0, ay, az})
      a = one!(zone, boss).entity.guid
      {:ok, :damaged, _} = damage(zone, a, player, 1)
      health_to(zone, a, player, 74)
      assert eventually(fn -> state_of(zone, a).stage == :gusts end, 6_000)
      assert eventually(fn -> length(alive(zone, gust, aethros_at)) == 3 end, 2_000)
      gusts = for g <- alive(zone, gust, aethros_at), do: g.entity.guid
      for g <- gusts, do: damage(zone, g, player, 1)

      # The player goes 65 m away; every Gust is past the 40 m of an ordinary creature on its way there.
      Instance.player_moved(zone, player, {ax - 65.0, ay, az}, {0.0, 0.0, 0.0})

      pulled = fn g ->
        c = Instance.get_creature(zone, g)

        at =
          BezgelorWorld.Zone.CreatureCombat.current_position(
            c,
            System.monotonic_time(:millisecond)
          )

        {c.ai.state, round(Context.distance(at, c.spawn_position))}
      end

      assert eventually(
               fn -> Enum.all?(gusts, &match?({:combat, m} when m >= 45, pulled.(&1))) end,
               15_000
             ),
             "the Gusts, their state and how far they are from where they came: #{inspect(Enum.map(gusts, pulled))}"

      Process.sleep(1_500)

      assert Enum.all?(gusts, &match?({:combat, _}, pulled.(&1))),
             "a Gust gave up: #{inspect(Enum.map(gusts, pulled))}"

      # Nobody is left: he starts again, without them.
      {:ok, _} = Instance.leave(zone, player)

      assert eventually(fn -> state_of(zone, a).stage == :fight end, 10_000),
             "he did not start again"

      assert eventually(fn -> alive(zone, gust, aethros_at) == [] end, 5_000),
             "the Gusts stay after the wipe"

      assert script_errors(zone) == []
    end
  end

  test "a completed Tempest wipes the group" do
    zone = start_lair()
    {ax, ay, az} = {-52.71, -48.69, 220.79}
    p1 = warrior(zone, 1, {ax - 3.0, ay, az})
    a = one!(zone, @aethros).entity.guid
    {:ok, :damaged, _} = damage(zone, a, p1, 1)
    health_to(zone, a, p1, 74)

    for g <- eventually(fn -> match(alive(zone, @gust, {ax, ay, az})) end, 2_000),
        do: kill(zone, g.entity.guid, p1)

    assert eventually(fn -> state_of(zone, a).stage == :tempest end, 2_000)

    trigger(zone, "Aethros", :on_timer, [:tempest_end, nil])
    assert eventually(fn -> match?({:ok, %{health: 0}}, Instance.get_entity(zone, p1)) end, 2_000)
    assert eventually(fn -> objective(zone, 842) == :failed end, 2_000)
  end

  test "Stormtalon: summoned in the arena, Static Wave interrupted or exploding, Eye of the Storm, the end" do
    zone = start_lair()
    arena = StormtalonsLair.arena()
    {x, y, z} = arena
    players = for n <- 1..6, do: warrior(zone, n, {x - 40.0 - n, y, z})
    [p1 | _] = players

    # Not before Aethros dies.
    trigger(zone, "StormtalonsLair", :on_signal, [:arena_entered, p1])
    assert alive(zone, @stormtalon, arena) == []
    a = one!(zone, @aethros).entity.guid
    {:ok, :killed, _} = kill(zone, a, p1)

    # Walking into the arena volume summons him (objective 540).
    Instance.player_moved(zone, p1, {x + 5.0, y, z}, {0.0, 0.0, 0.0})

    st =
      eventually(fn -> match(alive(zone, @stormtalon, arena)) end, 5_000) ||
        flunk("Stormtalon was not summoned")

    st = hd(st).entity.guid
    assert eventually(fn -> objective(zone, 540) == :succeeded end, 2_000)
    assert eventually(fn -> objective(zone, 314) == :active end, 2_000)

    {:ok, :damaged, _} = damage(zone, st, p1, 1)
    # Static Wave comes on a timer (retail logs: ~14 s, then every ~35 s), not at a health.
    health_to(zone, st, p1, 86)
    refute state_of(zone, st).wave
    thunder_call(zone, st, :timer)
    assert state_of(zone, st).wave
    assert_action(zone, {:cast, :self, 39_633, _})
    # Thunder Call proxies Static Wave 1.5 s after it goes off: its window opens then.
    assert_action(zone, {:timer, :wave_window, 1_500}, 2_000)
    assert eventually(fn -> state_of(zone, st).wave == true end, 5_000)

    # Three Kicks against interrupt armor 2 (a fourth to spare).
    # (A Kick can miss while he turns: two spare players kick if the wave still runs.)
    {first, spare} = Enum.split(players, 4)
    interrupt(zone, first, st)

    unless eventually(fn -> state_of(zone, st).wave == false end, 2_000),
      do: interrupt(zone, spare, st)

    assert eventually(fn -> state_of(zone, st).wave == false end, 3_000)

    # The second wave runs out: the explosion.
    health_to(zone, st, p1, 60)
    thunder_call(zone, st)
    assert eventually(fn -> state_of(zone, st).wave == true end, 5_000)
    trigger(zone, "Stormtalon", :on_timer, [:wave_end, nil])
    assert_action(zone, {:cast, :self, 40_014, _})
    refute state_of(zone, st).wave

    # Bring the dead back for the end.
    for p <- players,
        match?({:ok, %{health: 0}}, Instance.get_entity(zone, p)),
        do: Instance.resurrect(zone, p, 1)

    health_to(zone, st, p1, 49)
    assert state_of(zone, st).eye
    assert_action(zone, {:auto_attack, :self, false})
    # A Lightning Rod 5 s after the Eye's Thunder Call, and after each Thunder Call in it.
    assert_action(zone, {:timer, :rod, 5_000})
    trigger(zone, "Stormtalon", :on_timer, [:rod, nil])
    assert_action(zone, {:cast, :self, 39_793, _})
    assert_action(zone, {:cast, :self, 39_796, _, [follow_target: true]})
    # In the Eye, Static Wave is replaced ([DU]): the timer's Thunder Call is the Eye's own
    # (39800: damage and knockdown, no wave), then a rod; no Thunder Call 39633, no wave.
    calls = fn id -> Enum.count(actions(zone), &match?({_, {:cast, :self, ^id, _}}, &1)) end
    {waves, eye_calls} = {calls.(39_633), calls.(39_800)}
    trigger(zone, "Stormtalon", :on_signal, ["static_wave", nil])
    assert eventually(fn -> calls.(39_800) == eye_calls + 1 end, 2_000)

    assert eventually(
             fn -> Enum.count(actions(zone), &match?({_, {:timer, :rod, 5_000}}, &1)) >= 2 end,
             2_000
           )

    Process.sleep(300)
    assert calls.(39_633) == waves
    assert state_of(zone, st).wave == false

    {:ok, :killed, _} = kill(zone, st, p1)

    assert eventually(
             fn ->
               match?(%{145 => %{status: :success}}, public_events(zone)) or
                 public_events(zone)[145] == nil
             end,
             3_000
           )

    assert eventually(fn -> match(alive(zone, 40_770, arena)) end, 2_000)
    assert script_state(zone, "StormtalonsLair").complete
  end

  # Veteran: the Lightning Rod's player is disoriented for the rod's 15 s (Spell4 63801 "(V) Lightning Rod - Proxy
  # Disorient": CCStateSet 11 for 15 s; [DU]: "That player will be disoriented"); normal has no such spell.
  test "Eye of the Storm: the Lightning Rod's player is disoriented on veteran, not on normal" do
    cases = [{1, 33_406, 32_703, true}, {0, @stormtalon, @aethros, false}]

    for {difficulty, stormtalon, aethros, disorient?} <- cases do
      zone = start_lair(difficulty: difficulty)
      arena = StormtalonsLair.arena()
      {x, y, z} = arena
      [p1, _p2] = for n <- 1..2, do: warrior(zone, n, {x - 40.0 - n, y, z})
      {:ok, :killed, _} = kill(zone, one!(zone, aethros).entity.guid, p1)
      Instance.player_moved(zone, p1, {x + 5.0, y, z}, {0.0, 0.0, 0.0})

      st =
        eventually(fn -> match(alive(zone, stormtalon, arena)) end, 5_000) ||
          flunk("Stormtalon was not summoned")

      st = hd(st).entity.guid
      {:ok, :damaged, _} = damage(zone, st, p1, 1)
      health_to(zone, st, p1, 49)
      assert eventually(fn -> state_of(zone, st).eye end, 2_000)

      trigger(zone, "Stormtalon", :on_timer, [:rod, nil])
      assert_action(zone, {:cast, :self, 39_793, _})
      [rod] = for {_, {:cast, :self, 39_793, t}} <- actions(zone), uniq: true, do: t
      assert is_integer(rod)

      if disorient?,
        do: assert_action(zone, {:cast, :self, 63_801, ^rod}),
        else: refute(Enum.any?(actions(zone), &match?({_, {:cast, :self, 63_801, _}}, &1)))
    end
  end

  test "challenges: Stormtalon's Lightning Strike and the twisters lose theirs" do
    zone = start_lair()
    player = warrior(zone, 1, {15.8, 8.9, -5.3})
    caster = %{guid: 1, type: :creature, creature_id: @stormtalon}

    trigger(zone, "StormtalonsLair", :on_creature_spell, [caster, 39_596, [player]])
    trigger(zone, "StormtalonsLair", :on_creature_spell, [caster, 39_648, [player]])

    assert eventually(
             fn -> objective(zone, 2382) == :failed and objective(zone, 844) == :failed end,
             2_000
           )

    # A spell that hit nobody changes nothing.
    trigger(zone, "StormtalonsLair", :on_creature_spell, [caster, 39_596, []])
    assert objective(zone, 2381) == :active
  end
end
