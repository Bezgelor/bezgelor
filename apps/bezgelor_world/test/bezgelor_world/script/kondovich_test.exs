defmodule BezgelorWorld.Script.KondovichTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn_boss, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 218}]
end

defmodule BezgelorWorld.Script.KondovichTest do
  @moduledoc """
  Security Chief Kondovich's Security Sweep (Evil from the Ether, `Scripts.EvilFromTheEther.Kondovich`), on normal and on
  veteran, with the boss free to walk: his whirlwind strikes whoever stands in its circle at each beat and nobody else, he stands
  still for it, and an interrupt ends it for everybody.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.KondovichTest.Spawner
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.CreatureCombat

  @moduletag timeout: 180_000

  # (the phase of the run names 71287 on both difficulties)
  @kondovich 71_287
  @sweep 87_229
  @whirlwind 87_230
  @knockback 87_231
  @whirl_ms 9_000
  @sturdy 100_000_000

  @esper 3
  # Meditate (Spell4Base): a channel of 5 s on oneself.
  @meditate 19_028

  @near {5.0, 0.0, 0.0}
  @near_too {0.0, 0.0, 5.0}
  @far {25.0, 0.0, 0.0}
  @far_too {0.0, 0.0, 25.0}

  # -- helpers -----------------------------------------------------------------------------------------

  # His encounter as the game binds it, but for its pace: one sweep, soon after the pull.
  defp fight(difficulty, players, opts \\ []) do
    [{module, spec}] = Registry.lookup(:creature, @kondovich)
    first_ms = Keyword.get(opts, :first_ms, 150)

    abilities =
      Enum.map(spec.abilities, &%{&1 | first_ms: first_ms, every_ms: 60_000, jitter_ms: 0})

    spec = %{spec | abilities: abilities, auto_attack: Keyword.get(opts, :auto_attack, false)}
    refute spec.stationary

    zone =
      start_zone(
        scripts: [{:map, :all, Spawner, nil}, {:creature, [@kondovich], module, spec}],
        instance: %{kind: :expedition, owner: nil, difficulty: difficulty, defeated: []}
      )

    guids =
      for {position, i} <- Enum.with_index(players) do
        guid =
          enter(zone, connection(),
            id: 7_701 + i,
            position: position,
            luck: false,
            character: %{class: @esper, level: if(difficulty == 1, do: 50, else: 23)}
          )

        # (far above their maximum: a player who is on nobody's threat list is not in combat, and the zone would heal 0.5 %
        # of the maximum every 250 ms, more than a beat of the whirlwind takes, before anybody could see the hit)
        :ok =
          Instance.update_entity(
            zone,
            guid,
            &%{&1 | health: @sturdy, max_health: div(@sturdy, 2)}
          )

        guid
      end

    Instance.scripts(
      zone,
      {:signal_maps, :spawn_boss,
       {@kondovich, {0.0, 0.0, 0.0}, if(difficulty == 1, do: 50, else: 23)}}
    )

    boss =
      eventually(
        fn ->
          with [c | _] <- creatures_of(zone, @kondovich, {0.0, 0.0, 0.0}, 5.0),
               do: c.entity.guid,
               else: (_ -> nil)
        end,
        3_000
      )

    assert boss, "no boss: #{inspect(script_errors(zone), limit: 3)}"
    {:ok, :damaged, _} = damage(zone, boss, hd(guids), 1)

    assert eventually(fn -> @whirlwind in held(zone, boss) end, 5_000),
           "no whirlwind: #{inspect(held(zone, boss))}"

    {zone, boss, guids, System.monotonic_time(:millisecond)}
  end

  defp held(zone, guid),
    do: Auras.spell_ids(Map.get(Instance.get_creature(zone, guid) || %{}, :auras) || %{})

  defp zone_state({zone_id, instance_id}),
    do: :sys.get_state(Instance.via_tuple(zone_id, instance_id))

  defp info(zone, player), do: zone_state(zone).player_info[player]

  # The whirlwind's effects a player carries.
  defp carried(zone, player),
    do:
      for(
        id <- Auras.spell_ids(Map.get(info(zone, player), :auras) || %{}),
        id in [@whirlwind, @knockback],
        do: id
      )

  defp casting?(zone, player, base),
    do:
      Enum.any?(info(zone, player).caster.pending, fn {_, cast} ->
        cast.spell4.base_spell_id == base
      end)

  defp health(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e.health
  end

  # (nobody plays the client that a knockback throws: a player is where the test says)
  defp stand(zone, player, at) do
    Instance.player_moved(zone, player, at, {0.0, 0.0, 0.0})
    :ok = Instance.update_entity(zone, player, &%{&1 | position: at})
  end

  # How often each player lost health in `ms`, each held at its place.
  defp hits(zone, places, ms) do
    start = Map.new(places, fn {player, _} -> {player, {health(zone, player), 0}} end)

    start
    |> count_hits(zone, places, System.monotonic_time(:millisecond) + ms)
    |> Map.new(fn {player, {_, n}} -> {player, n} end)
  end

  defp count_hits(seen, zone, places, until) do
    if System.monotonic_time(:millisecond) >= until do
      seen
    else
      Process.sleep(50)

      for {player, at} <- places do
        {:ok, e} = Instance.get_entity(zone, player)
        if e.position != at, do: stand(zone, player, at)
      end

      seen
      |> Map.new(fn {player, {before, n}} ->
        now = health(zone, player)
        {player, {now, if(now < before, do: n + 1, else: n)}}
      end)
      |> count_hits(zone, places, until)
    end
  end

  defp knockbacks(zone),
    do: Enum.count(actions(zone), &match?({_, {:apply_aura, _, @knockback, _, _}}, &1))

  defp boss_at(zone, boss),
    do:
      CreatureCombat.current_position(
        Instance.get_creature(zone, boss),
        System.monotonic_time(:millisecond)
      )

  defp apart({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp interrupt(zone, boss, player) do
    Instance.set_target(zone, player, boss)

    assert eventually(
             fn -> Instance.scripts(zone, {:interrupt_target, player}) == :ok end,
             2_000
           ),
           "nothing to interrupt"
  end

  # A sweep under way, its only target dead, he gives up where he was spawned, and another player pulls him from `at`, his
  # own swings on. His next sweep begins 4 s after that.
  defp pulled_again(difficulty, at) do
    {zone, boss, [falls, comes], began} =
      fight(difficulty, [{2.0, 0.0, 0.0}, {40.0, 0.0, 0.0}], first_ms: 4_000, auto_attack: true)

    assert apart(boss_at(zone, boss), {0.0, 0.0, 0.0}) < 0.5,
           "he left the place he was spawned at"

    :ok = Instance.update_entity(zone, falls, &%{&1 | health: 0})

    assert eventually(
             fn -> Instance.get_creature(zone, boss).ai.state not in [:combat, :evade] end,
             3_000
           ),
           "he does not give up"

    stand(zone, comes, at)
    {:ok, :damaged, _} = damage(zone, boss, comes, 1)
    {zone, boss, comes, began}
  end

  defp wait_until_over(began) do
    left = began + @whirl_ms + 700 - System.monotonic_time(:millisecond)
    if left > 0, do: Process.sleep(left)
  end

  # -- tests -------------------------------------------------------------------------------------------

  test "his own module runs him, and he stands for the whirlwind's 9 s" do
    [{BezgelorWorld.Scripts.EvilFromTheEther.Kondovich, spec}] =
      Registry.lookup(:creature, @kondovich)

    assert [%{spell4_id: @sweep, stand_ms: @whirl_ms}] = spec.abilities
    {:ok, whirlwind} = BezgelorData.Store.get(:spells, @whirlwind)
    assert whirlwind.duration == @whirl_ms
  end

  for {name, difficulty} <- [{"normal", 0}, {"veteran", 1}] do
    describe "on #{name}" do
      @difficulty difficulty

      test "the whirlwind strikes who stands in it: walking out ends it, walking in late or coming back does not escape it" do
        {zone, _boss, [stays, leaves, comes], began} =
          fight(@difficulty, [@near, @near_too, @far])

        first = hits(zone, [{stays, @near}, {leaves, @near_too}, {comes, @far}], 1_800)
        assert first[stays] >= 2 and first[leaves] >= 2, "in the circle: #{inspect(first)}"
        assert first[comes] == 0, "outside the circle: #{inspect(first)}"
        assert eventually(fn -> knockbacks(zone) >= 2 end, 1_000), "both are knocked back"

        stand(zone, leaves, @far_too)
        stand(zone, comes, {-5.0, 0.0, 0.0})
        # (a tick under way as the player left may still land)
        Process.sleep(300)

        second =
          hits(zone, [{stays, @near}, {leaves, @far_too}, {comes, {-5.0, 0.0, 0.0}}], 2_500)

        assert second[leaves] == 0, "hit after walking out: #{inspect(second)}"
        assert second[stays] >= 3 and second[comes] >= 3, "in the circle: #{inspect(second)}"
        assert carried(zone, leaves) == []

        stand(zone, leaves, @near_too)
        third = hits(zone, [{leaves, @near_too}], 1_800)
        assert third[leaves] >= 2, "back in the circle: #{inspect(third)}"

        wait_until_over(began)

        after_it =
          hits(zone, [{stays, @near}, {leaves, @near_too}, {comes, {-5.0, 0.0, 0.0}}], 1_500)

        assert after_it |> Map.values() |> Enum.sum() == 0,
               "the whirlwind goes on after its 9 s: #{inspect(after_it)}"

        assert script_errors(zone) == []
      end

      test "a channel outside the circle goes on, also of a player who was hit and walked out" do
        {zone, _boss, [stays, leaves, outside], _began} =
          fight(@difficulty, [@near, @near_too, @far])

        assert eventually(fn -> health(zone, leaves) < @sturdy end, 3_000), "hit first"

        stand(zone, leaves, @far_too)
        Process.sleep(300)

        for player <- [leaves, outside] do
          Instance.cast_spell(zone, player, %{
            spell4_base_id: @meditate,
            target_id: player,
            client_cast_id: System.unique_integer([:positive])
          })
        end

        for player <- [leaves, outside],
            do:
              assert(
                eventually(fn -> casting?(zone, player, @meditate) end, 1_000),
                "the channel does not begin"
              )

        # (5 s long: most of it, with the whirlwind on)
        for _ <- 1..30 do
          Process.sleep(100)
          stand(zone, stays, @near)

          for player <- [leaves, outside],
              do: assert(casting?(zone, player, @meditate), "the channel was cut off")
        end
      end

      test "an interrupt ends it for everybody, and he moves again" do
        {zone, boss, [stays, leaves], _began} = fight(@difficulty, [@near, @near_too])
        before = hits(zone, [{stays, @near}, {leaves, @near_too}], 1_300)
        assert before[stays] >= 1 and before[leaves] >= 1, "in the circle: #{inspect(before)}"

        stand(zone, leaves, @far_too)
        interrupt(zone, boss, stays)

        assert eventually(fn -> @whirlwind not in held(zone, boss) end, 2_000),
               "the whirlwind stays on him"

        Process.sleep(300)

        thrown = knockbacks(zone)
        rest = hits(zone, [{stays, @near}, {leaves, @far_too}], 3_000)
        assert rest == %{stays => 0, leaves => 0}, "hit after the interrupt: #{inspect(rest)}"
        assert knockbacks(zone) == thrown, "knocked back after the interrupt"
        assert carried(zone, stays) == [] and carried(zone, leaves) == []

        from = boss_at(zone, boss)
        stand(zone, stays, {30.0, 0.0, 0.0})

        assert eventually(fn -> apart(boss_at(zone, boss), from) > 3.0 end, 10_000),
               "he does not move again"

        assert script_errors(zone) == []
      end

      test "he stands still while he whirls, and walks after his target when it is over" do
        {zone, boss, [target], began} = fight(@difficulty, [@near], auto_attack: true)
        from = boss_at(zone, boss)
        stand(zone, target, @far)

        for _ <-
              Stream.repeatedly(fn -> :ok end)
              |> Stream.take_while(fn _ ->
                System.monotonic_time(:millisecond) < began + 8_000
              end) do
          Process.sleep(200)
          stand(zone, target, @far)

          assert apart(boss_at(zone, boss), from) < 0.5,
                 "he walks: from #{inspect(from)} to #{inspect(boss_at(zone, boss))}"
        end

        assert eventually(fn -> apart(boss_at(zone, boss), from) > 3.0 end, 8_000),
               "he does not walk again"
      end

      test "a wipe ends it: nothing of the old sweep is left in a new pull inside its 9 s" do
        {zone, boss, [falls, comes], began} =
          fight(@difficulty, [@near, {40.0, 0.0, 0.0}], first_ms: 3_000)

        assert eventually(fn -> knockbacks(zone) >= 1 end, 3_000)
        :ok = Instance.update_entity(zone, falls, &%{&1 | health: 0})

        assert eventually(
                 fn -> Instance.get_creature(zone, boss).ai.state not in [:combat, :evade] end,
                 3_000
               ),
               "he does not give up"

        assert @whirlwind not in held(zone, boss)
        assert %{phase: nil} = state = script_state(zone, "Security Chief Kondovich")
        refute Map.has_key?(state, :whirl_until)

        # A new pull, before its own sweep begins.
        thrown = knockbacks(zone)
        stand(zone, comes, @near)
        {:ok, :damaged, _} = damage(zone, boss, comes, 1)
        before = hits(zone, [{comes, @near}], 1_800)
        assert System.monotonic_time(:millisecond) < began + @whirl_ms, "too late to show it"
        assert before[comes] == 0, "hit by the old sweep: #{inspect(before)}"
        assert knockbacks(zone) == thrown, "knocked back by the old sweep"

        # The new sweep: one beat a second, not two.
        assert eventually(fn -> @whirlwind in held(zone, boss) end, 3_000)
        new = hits(zone, [{comes, @near}], 3_300)
        assert new[comes] in 4..9, "hits in 3.3 s of the new sweep: #{inspect(new)}"
        assert (knockbacks(zone) - thrown) in 2..4
        assert script_errors(zone) == []
      end

      # (he stands for the 9 s of a sweep: a wipe where he was spawned ends that too)
      test "after a wipe he walks to whoever pulls him again inside the old 9 s" do
        {zone, boss, comes, began} = pulled_again(@difficulty, @far)
        from = boss_at(zone, boss)

        assert eventually(fn -> apart(boss_at(zone, boss), from) > 2.0 end, 3_000),
               "he does not walk to #{comes}"

        assert System.monotonic_time(:millisecond) < began + @whirl_ms, "too late to show it"
        assert script_errors(zone) == []
      end

      test "after a wipe he swings at whoever pulls him again inside the old 9 s" do
        {zone, boss, comes, began} = pulled_again(@difficulty, {2.0, 0.0, 0.0})

        assert eventually(fn -> health(zone, comes) < @sturdy end, 3_000), "he does not swing"
        assert System.monotonic_time(:millisecond) < began + @whirl_ms, "too late to show it"
        assert @whirlwind not in held(zone, boss), "that may be his new sweep"
        assert script_errors(zone) == []
      end

      test "a player who dies or goes, and his own death, leave nothing behind" do
        {zone, boss, [stays, dies, goes], _began} =
          fight(@difficulty, [@near, @near_too, {-5.0, 0.0, 0.0}])

        assert eventually(fn -> health(zone, goes) < @sturdy end, 3_000)

        :ok = Instance.update_entity(zone, dies, &%{&1 | health: 0})
        Instance.leave(zone, goes)
        on = hits(zone, [{stays, @near}], 1_800)
        assert on[stays] >= 2, "who stays is still hit: #{inspect(on)}"
        assert carried(zone, dies) == []

        {:ok, :killed, _} = damage(zone, boss, stays, 1_000_000_000)
        Process.sleep(300)
        thrown = knockbacks(zone)
        rest = hits(zone, [{stays, @near}], 2_000)
        assert rest[stays] == 0, "hit after his death: #{inspect(rest)}"
        assert knockbacks(zone) == thrown
        assert carried(zone, stays) == []
        assert script_errors(zone) == []
      end
    end
  end
end
