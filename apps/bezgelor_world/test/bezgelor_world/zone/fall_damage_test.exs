defmodule BezgelorWorld.Zone.FallDamageTest do
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorCore.Entity
  alias BezgelorWorld.Zone.FallDamage

  @guid 7

  setup do
    previous = Application.get_env(:bezgelor_world, :fall_damage)
    Application.put_env(:bezgelor_world, :fall_damage, :on)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :fall_damage, previous),
        else: Application.delete_env(:bezgelor_world, :fall_damage)
    end)
  end

  defp state(info \\ %{}) do
    %{
      zone_id: 51,
      entities: %{@guid => %Entity{guid: @guid, type: :player, health: 1000, max_health: 1000}},
      player_info: %{@guid => info}
    }
  end

  # A 40 m free fall onto flat ground, a position every 200 ms.
  defp fall(state, between \\ fn state, _i -> state end, t0 \\ 0) do
    [40.0, 39.6, 38.4, 36.4, 33.6, 30.0, 25.6, 20.4, 14.4, 7.6, 0.0]
    |> Enum.with_index()
    |> Enum.reduce(state, fn {y, i}, state ->
      state
      |> between.(i)
      |> FallDamage.moved(@guid, {0.0, y, 0.0}, t0 + i * 200, fn _, _ -> 0.0 end)
    end)
  end

  defp health(state), do: state.entities[@guid].health

  test "a fall takes health and leaves the player alive" do
    assert health(fall(state())) in 1..999
  end

  test "on is the default; log and off take nothing" do
    for mode <- [:log, :off] do
      Application.put_env(:bezgelor_world, :fall_damage, mode)
      assert health(fall(state())) == 1000
    end

    Application.delete_env(:bezgelor_world, :fall_damage)
    assert FallDamage.mode() == :on
  end

  # config/config.exs, as loaded for this run (no test override).
  @configured Application.compile_env(:bezgelor_world, :fall_damage)

  test "the configured default is on" do
    assert @configured == :on
  end

  test "taxis, vehicles, platforms and ghosts are exempt" do
    for info <- [%{taxi: %{}}, %{vehicle: %{}}, %{fall_platform: true}, %{ghost: %{}}] do
      assert health(fall(state(info))) == 1000
    end
  end

  # A rider took fall damage in retail: the client data gives riders their own immunities, which
  # an exempt rider would not need. The hoverboard zTrack's launches (Spell4 82933 and 82934, "Mount
  # Spell Mega Jump") and 88-Proof Boardwax (82341, a MountSpeedMultiplier boost) carry a
  # FallingDamageMultiplier with no value; the mount summon itself (Hoverboard (Flux) 38544), the
  # Riding License (52539) and Mount Sprint (80530) carry none.
  test "a mounted player takes a fall" do
    assert health(fall(state(%{mount: %{}}))) in 1..999
  end

  test "immunity (a falling damage multiplier with no value), slow fall, jump and gravity auras are exempt" do
    # 134 with no value: Safefall 27398, Falling Damage Immunity 63134, 44137's type 4; 180, 129
    # and 130: slow falls (79423 also sets 134 to x0), jump boosts, gravity.
    for property <- [129, 130, 134, 180] do
      aura = %{modifier: %{property: property, percentage: 0.0, flat: 0.0, per_level: 0.0}}
      assert health(fall(state(%{auras: %{1 => aura}}))) == 1000
    end
  end

  # The Halon Ring's low gravity 51514 (x0.25), and in the Augmentation Control Room 68 the override
  # 45404 (x4) with it: normal gravity again, and a fall costs what it does anywhere. A pull to the
  # ground (62631, x3) alone is no lower gravity either. The anti-gravity stimpack 32032 holds an
  # amount (0.25) and no multiplier: it exempts.
  test "gravity exempts while it is below normal" do
    gravity = fn percentage, flat ->
      modifier = %{property: 130, priority: 1, percentage: percentage, flat: flat, per_level: 0.0}
      %{modifier: modifier}
    end

    taken = fn auras -> 1000 - health(fall(state(%{auras: auras}))) end

    assert taken.(%{51_514 => gravity.(0.25, 0.0)}) == 0
    assert taken.(%{51_514 => gravity.(0.25, 0.0), 45_404 => gravity.(4.0, 0.0)}) == 585
    assert taken.(%{62_631 => gravity.(3.0, 0.0)}) == 585
    assert taken.(%{32_032 => gravity.(0.0, 0.25)}) == 0
  end

  # The Explorer's Safe Fall (Spell4 57781, 57782, 57783): FallingDamageMultiplier x0.7, x0.55,
  # x0.4. It reduces the fall, it does not exempt from it. 40 m: 585 without it.
  test "Safe Fall reduces the damage by its multiplier" do
    for {multiplier, taken} <- [{0.7, 409}, {0.55, 321}, {0.4, 234}] do
      aura = %{modifier: %{property: 134, priority: 1, percentage: multiplier, flat: 0.0, per_level: 0.0}}
      assert health(fall(state(%{auras: %{57_781 => aura}}))) == 1000 - taken
    end
  end

  test "two reducing auras multiply" do
    auras = %{
      1 => %{modifier: %{property: 134, priority: 1, percentage: 0.5, flat: 0.0, per_level: 0.0}},
      2 => %{modifier: %{property: 134, priority: 3, percentage: 0.5, flat: 0.0, per_level: 0.0}}
    }

    # 585 x 0.25 = 146.25
    assert health(fall(state(%{auras: auras}))) == 1000 - 146
  end

  test "a buff that ends in mid-air still covers the fall" do
    aura = %{modifier: %{property: 180}}

    between = fn
      state, 5 -> put_in(state.player_info[@guid], Map.delete(state.player_info[@guid], :auras))
      state, _ -> state
    end

    assert health(fall(state(%{auras: %{1 => aura}}), between)) == 1000
  end

  # The real client's first packet after an in-world teleport carries its whole movement
  # state, SetPlatform(0) included, though it stood on no platform; then it falls from
  # where the teleport put it (vm1, case F1: no [Fall] line for drops of 31 to 60 m).
  test "a platform report of no platform from a player on none does not cover the fall" do
    between = fn
      state, 0 -> FallDamage.platform(state, @guid, 0)
      state, _ -> state
    end

    assert health(fall(state(), between, System.monotonic_time(:millisecond))) in 1..999
  end

  test "stepping off a platform still covers the fall that follows" do
    between = fn
      state, 0 -> FallDamage.platform(state, @guid, 0)
      state, _ -> state
    end

    assert health(fall(state(%{fall_platform: true}), between, System.monotonic_time(:millisecond))) == 1000
  end

  test "a cast or a server move in mid-air covers the fall" do
    between = fn
      state, 5 -> FallDamage.exempt(state, @guid, 5 * 200)
      state, _ -> state
    end

    assert health(fall(state(), between)) == 1000
  end

  # GitHub #322: a player whom a spell's move throws, a vent's or a trampoline's, lands free once.
  describe "a thrown player" do
    # The steps of an arc from `from` over `apex` down to `to`, 100 ms apart (gravity 32), half a metre ahead each.
    defp arc(x, from, apex, to) do
      up = for i <- ceil(:math.sqrt((apex - from) / 16) * 10)..1//-1, do: apex - 0.16 * i * i
      down = for i <- 0..ceil(:math.sqrt((apex - to) / 16) * 10), do: apex - 0.16 * i * i
      heights = Enum.map(up, &max(&1, from)) ++ Enum.map(down, &max(&1, to))
      for {y, i} <- Enum.with_index(heights, 1), do: {x + i * 0.5, y / 1, 0.0}
    end

    defp walk(from_x, to_x, y), do: for(x <- from_x..to_x, do: {x / 1, y / 1, 0.0})

    # The player takes `steps`, 100 ms apart from `t0` on, as the zone has them: the entity first, then the fall.
    defp go(state, steps, t0, ground) do
      steps
      |> Enum.with_index()
      |> Enum.reduce(state, fn {{x, y, z}, i}, state ->
        state = put_in(state.entities[@guid].position, {x, y, z})
        FallDamage.moved(state, @guid, {x, y, z}, t0 + i * 100, fn x, _ -> ground.(x) end)
      end)
    end

    defp standing(y \\ 0.0), do: put_in(state().entities[@guid].position, {0.0, y, 0.0})
    defp thrown?(state), do: is_map_key(state.player_info[@guid], :fall_thrown)

    # Flat at 0, from 10 m ahead a ledge at -20, from 40 m ahead the bottom at -70.
    defp ledges(x) when x < 10, do: 0.0
    defp ledges(x) when x < 40, do: -20.0
    defp ledges(_x), do: -70.0

    test "lands free, on the height it left and on a lower ledge" do
      for {to, ground} <- [{0.0, fn _ -> 0.0 end}, {-20.0, &ledges/1}] do
        steps = arc(0.0, 0.0, 28.0, to)

        assert health(go(standing(), steps, 0, ground)) < 1000,
               "the fall to #{to} counts without the throw"

        landed = standing() |> FallDamage.thrown(@guid, 0, 4_000, 0) |> go(steps, 0, ground)
        assert health(landed) == 1000, "to #{to}"
      end
    end

    test "falls a second time as anybody does, while the time of the throw still runs" do
      over_the_edge = arc(40.0, -20.0, -20.0, -70.0)
      control = go(standing(-20.0), over_the_edge, 0, &ledges/1)
      assert health(control) in 1..999

      landed =
        standing()
        |> FallDamage.thrown(@guid, 0, 4_000, 0)
        |> go(arc(0.0, 0.0, 28.0, -20.0), 0, &ledges/1)
        |> go(walk(17, 39, -20.0), 3_500, &ledges/1)

      assert health(landed) == 1000
      refute thrown?(landed), "the landing did not end it"
      # (6 s after the throw: its 4 s and the 5 s of grace are not over)
      assert health(go(landed, over_the_edge, 6_000, &ledges/1)) == health(control)
    end

    test "a floor above the terrain is a landing too" do
      ground = fn _ -> -40.0 end
      fall = arc(20.0, 0.0, 0.0, -40.0)
      control = go(standing(), fall, 0, ground)
      assert health(control) in 1..999

      landed =
        standing()
        |> FallDamage.thrown(@guid, 0, 4_000, 0)
        |> go(arc(0.0, 0.0, 28.0, 0.0), 0, ground)
        |> go(walk(16, 19, 0.0), 3_500, ground)

      refute thrown?(landed)
      assert health(go(landed, fall, 4_500, ground)) == health(control)
    end

    test "passing close over a hilltop is no landing" do
      hill = fn x -> if x == 8.0, do: 26.0, else: 0.0 end
      steps = arc(0.0, 0.0, 28.0, 0.0)
      assert Enum.any?(steps, fn {x, y, _} -> x == 8.0 and abs(y - 26.0) <= 2.0 end)

      flown = standing() |> FallDamage.thrown(@guid, 0, 4_000, 0) |> go(steps, 0, hill)
      assert health(flown) == 1000
    end

    test "a second throw in the air starts anew, and is over with its own landing" do
      {up, _} = Enum.split(arc(0.0, 0.0, 28.0, 0.0), 18)
      {x, y, _} = List.last(up)
      flat = fn _ -> 0.0 end

      landed =
        standing()
        |> FallDamage.thrown(@guid, 0, 1_000, 0)
        |> go(up, 0, flat)
        |> FallDamage.thrown(@guid, 0, 1_000, 1_800)
        |> go(arc(x, y, y + 25.0, 0.0), 1_800, flat)
        |> go(walk(40, 43, 0.0), 5_500, flat)

      assert health(landed) == 1000
      refute thrown?(landed)
    end

    # (Spell4 53398 throws 1.5 s after its cast, 86763 2.5 s, 80165 10 s.)
    test "with a delay: the way walked until then is no flight, and the throw starts where it ends" do
      # 2.5 m down a slope in 1 s, and 0.4 s along its foot, before the throw. A walk's steps on the terrain would be a
      # landing.
      slope = fn x -> max(0.0, 2.5 - x * 0.5) end
      downhill = for i <- 1..10, do: {i * 0.5, slope.(i * 0.5), 0.0}
      foot = for i <- 1..4, do: {5.0 + i * 0.5, 0.0, 0.0}
      flight = arc(7.0, 0.0, 28.0, 0.0)

      walked =
        standing(2.5)
        |> FallDamage.thrown(@guid, 1_500, 500, 0)
        |> go(downhill ++ foot, 100, slope)

      assert thrown?(walked), "the walk ended the throw"
      assert walked.player_info[@guid].fall_thrown.from == 0.0
      refute walked.player_info[@guid].fall_thrown.left?

      control = update_in(walked.player_info[@guid], &Map.delete(&1, :fall_thrown))
      assert health(go(control, flight, 1_500, slope)) < 1000
      landed = go(walked, flight, 1_500, slope)
      assert health(landed) == 1000

      landed = go(landed, for(i <- 25..28, do: {i / 1, 0.0, 0.0}), 5_000, slope)
      refute thrown?(landed), "the landing did not end it"
    end

    test "with a delay: a fall before the throw costs what it costs, one the throw catches costs nothing" do
      control = fall(standing(40.0))
      assert health(control) < 1000
      early = fall(FallDamage.thrown(standing(40.0), @guid, 10_000, 500, 0))
      assert health(early) == health(control)
      assert thrown?(early)

      # Over an edge at 60 m, caught in the air 1.5 s later.
      flat = fn _ -> 0.0 end
      {falling, _} = Enum.split(arc(0.0, 60.0, 60.0, 0.0), 14)
      {x, y, _} = List.last(falling)

      caught =
        standing(60.0)
        |> FallDamage.thrown(@guid, 1_500, 500, 0)
        |> go(falling, 0, flat)
        |> go(arc(x, y, y + 10.0, 0.0), 1_500, flat)

      assert health(caught) == 1000
    end

    test "with a delay: an earlier throw lands free until it is over" do
      flat = fn _ -> 0.0 end

      landed =
        standing()
        |> FallDamage.thrown(@guid, 0, 4_000, 0)
        |> FallDamage.thrown(@guid, 10_000, 500, 100)
        |> go(arc(0.0, 0.0, 28.0, 0.0), 100, flat)
        |> go(walk(16, 19, 0.0), 3_500, flat)

      assert health(landed) == 1000
      assert thrown?(landed)
      assert landed.player_info[@guid].fall_thrown.before == nil
    end

    test "nothing of it is left when its time is over, landed or not" do
      thrown = FallDamage.thrown(standing(40.0), @guid, 0, 1_000, 0)
      assert health(fall(thrown, fn state, _ -> state end, 1_000)) == 1000

      later = fall(thrown, fn state, _ -> state end, 6_000)
      assert health(later) == health(fall(standing(40.0)))
      assert health(later) < 1000
      refute thrown?(later)
    end

    test "a player the zone does not know is not thrown" do
      assert FallDamage.thrown(standing(), 99, 0, 1_000, 0) == standing()
    end
  end

  # The log a test server is read by: each fall found says what it would cost, and a run of
  # fast steps that did not count says why.
  describe "the [Fall] log lines" do
    setup do
      previous = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous) end)
    end

    test "log mode tells what a fall would cost and takes nothing" do
      Application.put_env(:bezgelor_world, :fall_damage, :log)

      log =
        ExUnit.CaptureLog.capture_log([level: :info], fn ->
          send(self(), {:state, fall(state())})
        end)

      assert_received {:state, state}
      assert health(state) == 1000
      # Of the 40 m, the fall is measured from where the steps reach 10 m/s (38.4 m): 23.4 m
      # past the 15 m safe drop, 2.5 % a metre.
      assert log =~ "[Fall] player 7 world 51 fell 38.4 m at {0.0, 0.0, 0.0}"

      assert log =~
               "would take 585 of 1000 health (58.5 % of 1000 max; 23.4 m past the 15.0 m safe drop) (log)"
    end

    test "on mode says what it took" do
      log = ExUnit.CaptureLog.capture_log([level: :info], fn -> fall(state()) end)
      assert log =~ "took 585 of 1000 health"
      refute log =~ "FallingDamageMultiplier"
    end

    test "log mode says when a fall would kill, and takes nothing" do
      Application.put_env(:bezgelor_world, :fall_damage, :log)

      log =
        ExUnit.CaptureLog.capture_log([level: :info], fn ->
          send(self(), {:state, FallDamage.landed(state(), @guid, 60.0, {0.0, 0.0, 0.0})})
        end)

      assert_received {:state, state}
      assert health(state) == 1000
      assert log =~ "fell 60.0 m"
      assert log =~ "would take 1000 of 1000 health (100.0 % of 1000 max; 45.0 m past the 15.0 m safe drop): lethal (log)"
    end

    test "on mode hands a lethal fall to the zone's hit" do
      log =
        ExUnit.CaptureLog.capture_log([level: :info], fn ->
          hit = fn state, guid, amount -> send(self(), {:hit, guid, amount}) && state end
          FallDamage.landed(state(), @guid, 60.0, {0.0, 0.0, 0.0}, hit)
        end)

      assert_received {:hit, @guid, 1000}
      assert log =~ "took 1000 of 1000 health"
      assert log =~ ": lethal (on)"
    end

    test "a reduced fall says by what" do
      aura = %{modifier: %{property: 134, priority: 1, percentage: 0.4, flat: 0.0, per_level: 0.0}}

      log =
        ExUnit.CaptureLog.capture_log([level: :info], fn ->
          fall(state(%{auras: %{57_783 => aura}}))
        end)

      assert log =~ "took 234 of 1000 health (23.4 % of 1000 max; 23.4 m past the 15.0 m safe drop; " <>
                      "x0.4 FallingDamageMultiplier) (on)"
    end

    test "a fall under the safe drop is logged at no cost" do
      Application.put_env(:bezgelor_world, :fall_damage, :log)

      log =
        ExUnit.CaptureLog.capture_log([level: :info], fn ->
          [12.0, 11.6, 10.4, 8.4, 5.6, 2.0, 0.0]
          |> Enum.with_index()
          |> Enum.reduce(state(), fn {y, i}, st ->
            FallDamage.moved(st, @guid, {0.0, y, 0.0}, i * 200, fn _, _ -> 0.0 end)
          end)
        end)

      # Measured from 10.4 m (the first 10 m/s step) to the last position, 2 m up.
      assert log =~ "fell 8.4 m"
      assert log =~ "would take 0 of 1000 health"
    end

    test "a fast descent that ends off the terrain is logged as not counted, with why" do
      Application.put_env(:bezgelor_world, :fall_damage, :log)

      # 40 m down onto a floor 20 m above the terrain: the steps slow to a stop there.
      log =
        ExUnit.CaptureLog.capture_log([level: :info], fn ->
          [60.0, 59.6, 58.4, 56.4, 53.6, 50.0, 45.6, 40.4, 34.4, 27.6, 20.0, 20.0]
          |> Enum.with_index()
          |> Enum.reduce(state(), fn {y, i}, st ->
            FallDamage.moved(st, @guid, {0.0, y, 0.0}, i * 200, fn _, _ -> 0.0 end)
          end)
        end)

      assert log =~ "not counted: ended 20.0 m from the terrain"
      refute log =~ "fell"
    end
  end

  describe "/c death fall" do
    alias BezgelorWorld.Death.Commands

    test "shows and switches the mode on this server" do
      Application.put_env(:bezgelor_world, :fall_damage, :log)
      assert [status] = Commands.run(["fall"], %{})
      assert status =~ "Fall damage: log"

      assert [said] = Commands.run(["fall", "on"], %{character_name: "GM"})
      assert said =~ "now on"
      assert FallDamage.mode() == :on

      Commands.run(["fall", "off"], %{})
      assert FallDamage.mode() == :off
      assert [usage] = Commands.run(["fall", "sometimes"], %{})
      assert usage =~ "Usage"
      assert FallDamage.mode() == :off
    end
  end
end
