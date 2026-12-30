defmodule BezgelorWorld.Combat.CreatureKitPackTest do
  @moduledoc """
  The abilities of a kit in a pack (`Zone.CreatureAbilityRotation.kit_clock/4`, `crossed?/5`, issue #232), tick by tick on
  the shipped data: Warpwood Splintertooths of Wilderrun (Creature2 27506, level 35), whose kit is Root Eruption (35400). They stand
  in reach of a player who does not move. Without the rule a pack of three casts it three times within the first 8 s.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.CreatureAbilities
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, Creatures}

  # World 870 and a point in the air: no spawn is near, and nothing here asks for the ground.
  @world 870
  @at {0.0, 0.0, 0.0}
  @splintertooth 27_506
  @root_eruption 35_400
  # Foulflesh Brute, whose kit is Double Strike: it hits from 2.533 to 8.533 s after the cast starts.
  @brute 34_880
  @double_strike 49_350
  # Boreal Snowstalker, whose list is a captured one in this test (Yeti - Melee Charged Attack).
  @snowstalker 11_441
  @charged_attack 3_943
  @start 1_000_000
  @tick_ms 250
  @first_ms CreatureAbilityRotation.timings().first_use_ms
  @alone_ms CreatureAbilityRotation.timings().alone_first_use_ms
  # The time between two swings of the creatures here.
  @swing_ms 2_500
  # Between two casts at a player three of them fight: 6 s for each of the other two.
  @pack_of_three_ms 12_000

  setup do
    CreatureAbilities.reload()
    on_exit(&CreatureAbilities.reload/0)
  end

  defp player_at(position) do
    %{
      position: position,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 35,
      connection: nil,
      stealthed?: false,
      unseen: MapSet.new()
    }
  end

  # `fighters`: `{creature_id, player}` of each creature; it stands 3 m from its player. Returns the ability casts of
  # `ms` as `{ms into the fight, player}`.
  defp ability_casts(fighters, players, spell, ms) do
    {cs, by_guid} =
      fighters
      |> Enum.with_index()
      |> Enum.reduce({Creatures.new(@world), %{}}, fn {{creature_id, player}, n}, {cs, by_guid} ->
        {x, y, z} = players[player].position
        angle = 2 * :math.pi() * n / 3
        position = [x + 3.0 * :math.cos(angle), y, z + 3.0 * :math.sin(angle)]

        {{:ok, guid}, cs} =
          Creatures.spawn_dynamic(cs, %{
            creature_id: creature_id,
            position: position,
            faction1: 171
          })

        {Creatures.enter_combat(cs, guid, player, @start), Map.put(by_guid, guid, player)}
      end)

    {casts, _cs} =
      Enum.flat_map_reduce(0..div(ms, @tick_ms), cs, fn n, cs ->
        {cs, casts} = Creatures.tick(cs, players, @start + n * @tick_ms, seed: true)
        {for({guid, %{spell4_id: ^spell}} <- casts, do: {n * @tick_ms, by_guid[guid]}), cs}
      end)

    casts
  end

  # A Brute 3 m from the origin in a fight with `player` from `ms` on.
  defp brute(cs, angle, player, ms, {x, y, z} \\ @at) do
    position = [x + 3.0 * :math.cos(angle), y, z + 3.0 * :math.sin(angle)]

    {{:ok, guid}, cs} =
      Creatures.spawn_dynamic(cs, %{creature_id: @brute, position: position, faction1: 171})

    {guid, Creatures.enter_combat(cs, guid, player, @start + ms)}
  end

  # Its Double Strike has been due for long and so is its next swing: it casts as soon as it may.
  defp due(cs, guid) do
    at_once = %{ability_ready: %{@double_strike => @start - 600_000}, next_attack_at: nil}
    Creatures.update(cs, guid, &Map.merge(&1, at_once))
  end

  # The Double Strikes from `from` to `to` ms into the fight, as `{ms, creature}`.
  defp strikes(cs, players, from, to) do
    Enum.flat_map_reduce(from..to//@tick_ms, cs, fn ms, cs ->
      {cs, casts} = Creatures.tick(cs, players, @start + ms, seed: true)
      {for({guid, %{spell4_id: @double_strike}} <- casts, do: {ms, guid}), cs}
    end)
  end

  # The first creature is due and casts at player 1 in the first tick.
  defp first_strike(cs, guid, players) do
    {strikes, cs} = cs |> due(guid) |> strikes(players, 0, 0)
    assert strikes == [{0, guid}]
    cs
  end

  # Both cast, and 6 s pass between a cast of the one and the next of the other.
  defp assert_in_turns(strikes, guids) do
    assert strikes |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort() == Enum.sort(guids)

    for [{t1, a}, {t2, b}] <- Enum.chunk_every(strikes, 2, 1, :discard),
        a != b,
        do: assert(t2 - t1 >= 6_000, inspect(strikes))
  end

  defp gaps(casts),
    do:
      casts
      |> Enum.map(&elem(&1, 0))
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [a, b] -> b - a end)

  test "a creature alone casts it 2 to 4 s into the fight, or in place of the next swing after that" do
    {low, high} = @alone_ms

    for _ <- 1..10 do
      assert [{first, 1} | _] =
               ability_casts(
                 [{@splintertooth, 1}],
                 %{1 => player_at(@at)},
                 @root_eruption,
                 30_000
               )

      assert first in low..(high + @swing_ms + @tick_ms)
    end
  end

  test "a creature of level 6 or lower does not begin sooner alone" do
    {low, _high} = @first_ms

    # The Boreal Snowstalker is of level 3.
    CreatureAbilities.put_index(
      Map.put(CreatureAbilities.index(), @snowstalker, {:ours, [@charged_attack]})
    )

    for _ <- 1..10 do
      assert [{first, 1} | _] =
               ability_casts(
                 [{@snowstalker, 1}],
                 %{1 => player_at(@at)},
                 @charged_attack,
                 30_000
               )

      assert first >= low
    end
  end

  # Attacking together, neither knows of the other in its first tick.
  test "two that attack together keep the times of a pack" do
    {low, _high} = @first_ms

    CreatureAbilities.put_index(
      Map.put(CreatureAbilities.index(), @snowstalker, {:ours, [@charged_attack]})
    )

    pack = List.duplicate({@snowstalker, 1}, 2)

    for _ <- 1..10 do
      casts = ability_casts(pack, %{1 => player_at(@at)}, @charged_attack, 30_000)
      assert casts |> hd() |> elem(0) >= low, inspect(casts)
    end
  end

  test "three on one player take turns: 12 s between two casts, whoever casts" do
    {low, _high} = @first_ms

    pack = List.duplicate({@splintertooth, 1}, 3)
    casts = ability_casts(pack, %{1 => player_at(@at)}, @root_eruption, 90_000)

    assert length(casts) >= 4, "the pack hardly casts: #{inspect(casts)}"
    assert casts |> hd() |> elem(0) >= low + @pack_of_three_ms
    assert Enum.all?(gaps(casts), &(&1 >= @pack_of_three_ms)), inspect(casts)
  end

  # A cast takes 60 % of the health of a player who runs along with it: of two at the same moment they die.
  test "two on one player: a cast begins to hit once the other's is over" do
    pack = List.duplicate({@brute, 1}, 2)
    casts = ability_casts(pack, %{1 => player_at(@at)}, @double_strike, 90_000)

    assert length(casts) >= 4, "the pack hardly casts: #{inspect(casts)}"
    assert Enum.all?(gaps(casts), &(&1 >= 8_533 - 2_533)), inspect(casts)
  end

  test "one that joins right after another's cast waits" do
    players = %{1 => player_at(@at)}
    {a, cs} = brute(Creatures.new(@world), 0.0, 1, 0)
    cs = first_strike(cs, a, players)

    {b, cs} = brute(cs, 2.0, 1, 0)
    {strikes, _cs} = cs |> due(b) |> strikes(players, 250, 30_000)
    assert_in_turns([{0, a} | strikes], [a, b])
  end

  test "one that turns to the player right after another's cast waits" do
    players = %{1 => player_at(@at), 2 => player_at({4.0, 0.0, 0.0})}
    {a, cs} = brute(Creatures.new(@world), 2.0, 1, 0)
    {b, cs} = brute(cs, 0.0, 2, 0)
    cs = first_strike(cs, a, players)

    {strikes, _cs} =
      cs
      |> Creatures.transfer_threat(b, 1, 1_000_000, @start)
      |> due(b)
      |> strikes(players, 250, 30_000)

    assert_in_turns([{0, a} | strikes], [a, b])
  end

  test "one waits though the other turned away after its cast" do
    players = %{1 => player_at(@at), 2 => player_at({4.0, 0.0, 0.0})}
    {a, cs} = brute(Creatures.new(@world), 0.0, 1, 0)
    {b, cs} = brute(cs, 2.0, 1, 0)
    cs = first_strike(cs, a, players)

    {[], cs} =
      cs |> Creatures.transfer_threat(a, 2, 1_000_000, @start) |> strikes(players, 250, 500)

    {strikes, _cs} = cs |> due(b) |> strikes(players, 750, 30_000)
    assert_in_turns([{0, a} | strikes], [a, b])
  end

  test "one waits though the other went home after its cast, and that one waits when it is back" do
    players = %{1 => player_at(@at)}
    {a, cs} = brute(Creatures.new(@world), 0.0, 1, 0)
    {b, cs} = brute(cs, 2.0, 1, 0)
    cs = first_strike(cs, a, players)

    # Too far from where its fight began, which is a step away: it is home at once.
    {[], cs} =
      cs
      |> Creatures.update(a, &Map.merge(&1, %{leash_position: {3.3, 0.0, 0.0}, leash_range: 0.1}))
      |> strikes(players, 250, 250)

    refute 1 in Map.keys(cs.creatures[a].ai.threat_table)
    {[], cs} = cs |> due(b) |> strikes(players, 500, 5_750)

    # Its next swing is due as the 6 s are over, before the other is back: now it is the other that has to wait.
    {early, cs} = cs |> due(b) |> strikes(players, 6_000, 7_000)
    assert [{_, ^b}] = early

    {late, _cs} =
      cs
      |> Creatures.update(a, &Map.delete(&1, :leash_range))
      |> Creatures.enter_combat(a, 1, @start + 7_000)
      |> due(a)
      |> strikes(players, 7_250, 30_000)

    assert_in_turns([{0, a} | early ++ late], [a, b])
  end

  test "creatures on two players who stand side by side take turns" do
    players = %{1 => player_at(@at), 2 => player_at({10.0, 0.0, 0.0})}
    {a, cs} = brute(Creatures.new(@world), 2.0, 1, 0)
    {b, cs} = brute(cs, 0.0, 2, 0, {10.0, 0.0, 0.0})
    {strikes, _cs} = cs |> due(a) |> due(b) |> strikes(players, 0, 30_000)
    assert_in_turns(strikes, [a, b])
  end

  test "creatures on different players do not wait for each other" do
    {_low, high} = @first_ms
    players = %{1 => player_at(@at), 2 => player_at({60.0, 0.0, 0.0})}

    casts =
      ability_casts([{@splintertooth, 1}, {@splintertooth, 2}], players, @root_eruption, 30_000)

    for player <- [1, 2] do
      assert {first, ^player} = Enum.find(casts, &(elem(&1, 1) == player))
      assert first <= high + 4_000
    end
  end

  test "creatures with a list of their own keep their timing in a pack" do
    CreatureAbilities.put_index(%{@snowstalker => {:ours, [@charged_attack]}})
    {_low, high} = @first_ms

    pack = List.duplicate({@snowstalker, 1}, 3)
    casts = ability_casts(pack, %{1 => player_at(@at)}, @charged_attack, 30_000)

    assert Enum.count(casts, &(elem(&1, 0) <= high + 4_000)) == 3, inspect(casts)
  end
end
