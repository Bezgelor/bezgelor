defmodule BezgelorWorld.Script.ThrownAttackLandsTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :enemy, level: level, faction: 691}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.ThrownAttackLandsTest do
  @moduledoc """
  An attack of the Malgrave Trail hurts a player who stays where it is thrown. An enemy throws it from an invisible unit at
  the player's place (`hazard`): that unit has to stay until the spell hits, and the spell has to draw an area. Thundering Slam
  draws none: it is the enemy's own cast, at everyone round it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Script.{Encounter, EncounterSpec, Registry, SpellRows}
  alias BezgelorWorld.Script.ThrownAttackLandsTest.Driver

  @damage 8
  @sturdy 100_000_000
  @at {0.0, 0.0, 0.0}

  # {enemy, its attack, difficulty, level}
  @attacks [
    {19_508, "Furious Swing", "normal", 45},
    {19_508, "Furious Swing", "veteran", 50},
    {19_501, "Furious Swing", "veteran", 50},
    {19_522, "Bladestrike", "normal", 45},
    {19_522, "Bladestrike", "veteran", 50},
    {19_496, "Burrowed Ambush", "normal", 45},
    {19_523, "Thundering Slam", "veteran", 50},
    {19_528, "Thundering Slam", "veteran", 50},
    # (its damage on veteran is a row of its own)
    {24_894, "Ink Bomb", "veteran", 50}
  ]

  defp spec_of(creature_id, difficulty) do
    assert [args] =
             for(
               {_module, %{abilities: _} = args} <- Registry.lookup(:creature, creature_id),
               do: args
             )

    EncounterSpec.for_run(args, difficulty)
  end

  # The attack alone, soon and again and again, by an enemy that stands and does not swing.
  defp only(spec, name, stands?, every_ms) do
    assert [ability] = Enum.filter(spec.abilities, &(&1.name == name))

    %{
      spec
      | abilities: [
          %{ability | index: 0, first_ms: 200, every_ms: every_ms, jitter_ms: 0, phases: nil}
        ],
        auto_attack: false,
        stationary: stands?
    }
  end

  defp health(zone, player) do
    {:ok, %{health: health}} = Instance.get_entity(zone, player)
    health
  end

  defp fight(creature_id, name, difficulty, level, opts \\ []) do
    spec =
      creature_id
      |> spec_of(difficulty)
      |> only(name, Keyword.get(opts, :stands?, true), Keyword.get(opts, :every_ms, 5_000))

    zone =
      start_zone(
        instance: %{
          kind: :adventure,
          owner: nil,
          difficulty: if(difficulty == "veteran", do: 1, else: 0),
          defeated: []
        },
        scripts: [{:map, :all, Driver, nil}, {:creature, [creature_id], Encounter, spec}]
      )

    player = sturdy(zone, Keyword.get(opts, :at, {3.0, 0.0, 0.0}), level, 1)
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, @at, level}})

    enemy =
      eventually(
        fn -> Enum.find_value(creatures_of(zone, creature_id, @at, 5.0), & &1.entity.guid) end,
        3_000
      )

    assert enemy, "#{creature_id} did not come: #{inspect(script_errors(zone), limit: 3)}"
    {zone, player, enemy}
  end

  defp sturdy(zone, position, level, n) do
    player =
      enter(zone, connection(),
        id: 7_000 + n,
        position: position,
        character: [level: level],
        luck: false
      )

    :ok = Instance.update_entity(zone, player, &%{&1 | health: @sturdy, max_health: @sturdy})
    player
  end

  defp casts(zone), do: for({_, {:cast, _, _, _} = cast} <- actions(zone), do: cast)

  # The Dreglord's Mortar (66100) drops four bombs of 2.5 m on the place it was thrown at, 2, 3, 4 and 5 s after the throw, and
  # ten of 1 m around it, none nearer than 5.7 m. Who steps out in time is hit by none of them, who stays by all four.
  for {difficulty, level} <- [{"normal", 45}, {"veteran", 50}] do
    test "Mortar of the Blisterbone Dreglord spares who leaves within two seconds (#{difficulty})" do
      {zone, leaves, enemy} =
        fight(19_818, "Mortar (below half)", unquote(difficulty), unquote(level),
          every_ms: 60_000
        )

      stays = sturdy(zone, {3.0, 0.0, 0.0}, unquote(level), 2)
      join_fight(zone, enemy, [leaves, stays])

      thrown =
        eventually(
          fn -> Enum.any?(casts(zone), &match?({:cast, {:spawned, _}, 66_100, _}, &1)) end,
          5_000
        )

      assert thrown, "nothing thrown: #{inspect(script_errors(zone), limit: 3)}"

      Process.sleep(1_400)
      Instance.player_moved(zone, leaves, {7.0, 0.0, 0.0}, {0.0, 0.0, 0.0})
      Process.sleep(1_100)
      first = @sturdy - health(zone, stays)
      Process.sleep(3_300)
      all = @sturdy - health(zone, stays)

      assert first > 0, "the first bomb spared who stayed"

      assert all > 2.5 * first,
             "not four bombs on who stayed: #{first} after the first, #{all} in all"

      assert @sturdy - health(zone, leaves) == 0, "it hit who had left"
      assert script_errors(zone) == []
    end
  end

  for {creature_id, name, difficulty, level} <- @attacks do
    test "#{name} of #{creature_id} hurts who stays in it (#{difficulty})" do
      name = unquote(name)

      {zone, player, enemy} =
        fight(unquote(creature_id), name, unquote(difficulty), unquote(level))

      {:ok, :damaged, _} = damage(zone, enemy, player, 1)

      # (three casts at least: one hit in twenty is deflected)
      assert eventually(fn -> health(zone, player) < @sturdy end, 17_000),
             "#{name} hurt nobody: #{inspect(casts(zone), limit: 5)}"

      assert script_errors(zone) == []
    end
  end

  test "Thundering Slam hurts everyone next to the enemy, whoever it fights, and nobody farther away" do
    {zone, player, enemy} = fight(19_523, "Thundering Slam", "veteran", 50)
    beside = sturdy(zone, {-6.6, 0.0, 0.0}, 50, 2)
    away = sturdy(zone, {0.0, 0.0, 7.2}, 50, 3)
    join_fight(zone, enemy, [player, beside, away])

    assert eventually(
             fn -> health(zone, beside) < @sturdy and health(zone, player) < @sturdy end,
             17_000
           ),
           "who stands beside it was spared: #{inspect(casts(zone), limit: 5)}"

    assert health(zone, away) == @sturdy
    assert script_errors(zone) == []
  end

  # (it stops between 5.9 m and 6.65 m from the player, by the way it comes)
  for {creature_id, far} <- [{19_523, 12.0}, {19_523, 14.0}, {19_528, 14.0}] do
    test "Thundering Slam of #{creature_id} hurts the player it walks up to from #{far} m, where it stops" do
      {id, at} = {unquote(creature_id), {0.0, 0.0, unquote(far)}}

      {zone, player, enemy} =
        fight(id, "Thundering Slam", "veteran", 50, stands?: false, at: at)

      {:ok, :damaged, _} = damage(zone, enemy, player, 1)

      assert eventually(fn -> health(zone, player) < @sturdy end, 17_000),
             "the Slam missed who it fights: #{inspect(casts(zone), limit: 5)}"

      # (it came to them: it did not hit from where it stood)
      assert [_] = creatures_of(zone, id, at, 6.7)
      assert script_errors(zone) == []
    end
  end

  # Every attack thrown from a unit in the adventure's document, on both difficulties.
  defp thrown do
    for {"malgrave-trail" <> _ = source, spec} <- EncounterSpec.load_instance_encounters(),
        %{hazard: %{}} = ability <- spec.abilities,
        uniq: true,
        do: {source, ability.name, ability.spell4_id, ability.hazard.linger_ms}
  end

  test "a spell thrown from a unit has an area: without one it would hit the unit alone" do
    assert length(thrown()) > 10

    assert for(
             {source, name, spell, _ms} <- thrown(),
             Store.get_spell4_telegraphs(spell) == [],
             do: {source, name, spell}
           ) == []
  end

  # When the spell first deals damage, by a row of its own or of a spell it proxies.
  defp first_hit_ms(spell, depth \\ 2) do
    own = for row <- SpellRows.rows(spell, @damage), ms = SpellRows.row_ms(spell, row), do: ms

    proxied =
      for child <- SpellRows.proxied(spell),
          depth > 0 and child != spell,
          at = SpellRows.proxy_ms(spell, child),
          ms = first_hit_ms(child, depth - 1),
          do: at + ms

    Enum.min(own ++ proxied, fn -> nil end)
  end

  # (half a second longer than the first hit, as `lingers` in tools/research/crimelords_kits.py has it)
  test "a thrown unit is still there when its spell first hits" do
    timed =
      for {source, name, spell, linger_ms} <- thrown(),
          hit = first_hit_ms(spell),
          do: {source, name, spell, stays_ms: linger_ms, hits_ms: hit}

    # (one that hits through a spell it proxies is among them)
    assert Enum.any?(timed, &(elem(&1, 2) == 39_352))
    assert Enum.filter(timed, fn {_, _, _, t} -> t[:stays_ms] < t[:hits_ms] + 500 end) == []
  end
end
