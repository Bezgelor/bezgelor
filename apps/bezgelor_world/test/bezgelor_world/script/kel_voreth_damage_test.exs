defmodule BezgelorWorld.Script.KelVorethDamageTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  # A map script the test signals to spawn one hostile creature at a level.
  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.KelVorethDamageTest do
  @moduledoc """
  Measures the damage of the Ruins of Kel Voreth's bosses (normal, level 25) in a real zone instance
  (ScriptCase): spawn one boss with its encounter as production binds it (`Registry.lookup/2`), keep only the
  ability being measured, pull it, and read the player's health every 10 ms. Prints each hit; run the same file
  on two branches and compare. The player has no armor or shield, so a hit is the formula's number before
  mitigation.

      mix test test/bezgelor_world/script/kel_voreth_damage_test.exs

  The assertions only check that the ability hit and that no damage scale shrinks it below the client's
  numbers (on a branch with the old 0.08 the hits are about 12.5 times smaller and the bounds fail).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.KelVorethDamageTest.Spawner

  @grond 32_534
  @gurka 33_049
  @drokk 32_536
  @trogun 32_531

  @level 25
  @hp 10_000_000
  @boss_at {0.0, 0.0, 0.0}
  # in front of the boss (yaw 0 faces -z)
  @player_at {0.0, 0.0, -2.0}
  # Grond's swings (37281/37282) hit a cone (TelegraphDamage 1406) that starts 8 m out, drawn from 7 m for a player with a
  # hit radius of 1 m: a player at his feet is not in it
  @grond_player_at {0.0, 0.0, -8.0}

  test "Grond: auto attack, Thrash, Headbutt" do
    measure(@grond, "auto attack", [], true, 8_000, @grond_player_at)
    measure(@grond, "Thrash", ["Thrash"], false, 10_000, @grond_player_at)
    measure(@grond, "Headbutt", ["Headbutt"], false, 10_000, @grond_player_at)
  end

  test "Darkwitch Gurka: auto attack, Deadly Defilement" do
    measure(@gurka, "auto attack", [], true, 8_000)
    measure(@gurka, "Deadly Defilement", ["Deadly Defilement"], false, 12_000)
  end

  # Afflicted Soil (44303) is a field: 17 circles of 4 m that stay for the spell's 9 s and tick every 250 ms on whoever
  # stands in them (upstream #2456: the ticks went on after the player left, as an aura the cast left on them). The
  # player stands in the middle circle (round Gurka), walks out after 4 s, comes back at 7 s; the field ends 9 s after
  # it went off (about 2 s in: 0.5 s to the cast, 1.5 s cast).
  test "Darkwitch Gurka: Afflicted Soil ticks only on who stands in it" do
    spec = spec(@gurka, ["Afflicted Soil"], false)
    spec = %{spec | abilities: Enum.map(spec.abilities, &%{&1 | every_ms: 60_000})}

    zone =
      start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [@gurka], Encounter, spec}])

    player =
      enter(zone, connection(),
        position: @player_at,
        health: @hp,
        luck: false,
        character: [level: @level]
      )

    :ok = Instance.update_entity(zone, player, &%{&1 | health: @hp, max_health: @hp})
    Instance.scripts(zone, {:signal_maps, :spawn, {@gurka, @boss_at, @level}})

    boss = eventually(fn -> List.first(creatures_of(zone, @gurka, @boss_at, 5.0)) end, 3_000)
    assert boss, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    {:ok, :damaged, _} = damage(zone, boss.entity.guid, player, 1)
    t0 = now()
    # (40 m in front of her: no circle within 20 m)
    out = {0.0, 0.0, -40.0}

    inside = sample(zone, player, health(zone, player), t0, t0 + 4_000, [])
    Instance.player_moved(zone, player, out, {0.0, 0.0, 0.0})
    # (a tick under way as the player left may still land)
    Process.sleep(300)
    outside = sample(zone, player, health(zone, player), t0, t0 + 7_000, [])
    Instance.player_moved(zone, player, @player_at, {0.0, 0.0, 0.0})
    back = sample(zone, player, health(zone, player), t0, t0 + 10_000, [])
    Process.sleep(2_000)
    over = sample(zone, player, health(zone, player), t0, t0 + 15_000, [])

    for {label, hits} <- [
          {"in the circle", inside},
          {"walked out", outside},
          {"back in", back},
          {"field over", over}
        ],
        do: report(boss.entity.name, "Afflicted Soil, #{label}", nil, hits)

    IO.puts("  spells {id, starts, executions}: #{inspect(started_spells())}")
    assert length(inside) >= 4, "standing in the circle: #{length(inside)} ticks"
    assert outside == [], "ticks after walking out of the field: #{inspect(outside)}"
    assert length(back) >= 4, "walking back in: #{length(back)} ticks"
    assert over == [], "ticks after the field's 9 s: #{inspect(over)}"
  end

  test "Slavemaster Drokk: auto attack, Homing Barrage" do
    measure(@drokk, "auto attack", [], true, 8_000)
    measure(@drokk, "Homing Barrage", ["Homing Barrage"], false, 12_000)
  end

  # (Molten Breath is the serpent heads' now, the map script's, not his)
  test "Forgemaster Trogun: auto attack, Volcanic Strike" do
    measure(@trogun, "auto attack", [], true, 8_000)
    measure(@trogun, "Volcanic Strike", ["Volcanic Strike"], false, 12_000)
  end

  # -- helpers ---------------------------------------------------------------------------------------------

  # The boss's encounter spec as production binds it, with only the abilities in `keep` (each first after
  # 500 ms, then every 5 s, in every phase) and the auto attack on or off. Everything else, the tuning
  # included, stays as the data file has it.
  defp spec(creature_id, keep, auto?) do
    spec =
      Registry.lookup(:creature, creature_id)
      |> Enum.find_value(fn {m, s} -> if m == Encounter, do: s end) ||
        flunk("no encounter bound to #{creature_id}")

    abilities =
      spec.abilities
      |> Enum.filter(&(&1.name in keep))
      |> Enum.uniq_by(& &1.name)
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: 500, every_ms: 5_000, jitter_ms: 0, phases: nil} end)

    %{spec | abilities: abilities, auto_attack: if(auto?, do: spec.auto_attack, else: false), stationary: true}
  end

  # Spawn the boss, pull it, read the player's health every 10 ms for `ms`; print and return the hits.
  defp measure(creature_id, label, keep, auto?, ms, player_at \\ @player_at) do
    spec = spec(creature_id, keep, auto?)
    zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [creature_id], Encounter, spec}])
    player = enter(zone, connection(), position: player_at, health: @hp, luck: false, character: [level: @level])
    # (the health option is capped at the character's maximum: set both, or the first big hit kills)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: @hp, max_health: @hp})
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, @boss_at, @level}})

    boss = eventually(fn -> List.first(creatures_of(zone, creature_id, @boss_at, 5.0)) end, 3_000)
    assert boss, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    {:ok, :damaged, _} = damage(zone, boss.entity.guid, player, 1)

    t0 = now()
    hits = sample(zone, player, health(zone, player), t0, t0 + ms, [])
    scale = spec |> Map.get(:tuning, %{}) |> Map.get("normal", %{}) |> Map.get(:damage_scale)
    report(boss.entity.name, label, scale, hits)
    # (which spells were cast meanwhile: the hits are read from the health, so this names their source)
    IO.puts("  spells {id, starts, executions}: #{inspect(started_spells())}")
    assert hits != [], "#{label}: no hit in #{ms} ms"
    # At level 25 a boss hit without a damage scale is hundreds; with 0.08 it was a few dozen.
    assert Enum.max(Enum.map(hits, &elem(&1, 1))) > 100, "#{label}: hits look scaled down"
    hits
  end

  defp sample(zone, player, last, t0, deadline, acc) do
    if now() >= deadline do
      Enum.reverse(acc)
    else
      Process.sleep(10)
      current = health(zone, player)
      acc = if current < last, do: [{now() - t0, last - current} | acc], else: acc
      sample(zone, player, current, t0, deadline, acc)
    end
  end

  defp report(name, label, scale, hits) do
    amounts = Enum.map(hits, &elem(&1, 1))
    gaps = hits |> Enum.map(&elem(&1, 0)) |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> b - a end)

    IO.puts("""

    #{name} #{label} (damage_scale #{inspect(scale)}): #{length(hits)} hits, min #{Enum.min(amounts, fn -> 0 end)}, \
    max #{Enum.max(amounts, fn -> 0 end)}, mean #{mean(amounts)}, mean gap #{mean(gaps)} ms
      #{Enum.map_join(hits, "  ", fn {t, d} -> "#{t}ms:#{d}" end)}\
    """)
  end

  # The spells cast meanwhile, from the packets waiting in the mailbox: `{spell4_id, starts, executions}`. A
  # ServerSpellStart carries the cast id (32 bits) and the Spell4 id (18); a ServerSpellGo (an execution: a phase, a
  # tick) only the cast id, so it is counted for the spell its cast started.
  defp started_spells(starts \\ %{}, gos \\ []) do
    alias BezgelorProtocol.PacketReader

    receive do
      {:sent, :server_spell_start, data, _} ->
        {:ok, cast, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, id, _} = PacketReader.read_bits(reader, 18)
        started_spells(Map.put(starts, cast, id), gos)

      {:sent, :server_spell_go, data, _} ->
        {:ok, cast, _} = PacketReader.read_uint32(PacketReader.new(data))
        started_spells(starts, [cast | gos])

      {:sent, _op, _data, _} ->
        started_spells(starts, gos)
    after
      0 ->
        started = starts |> Map.values() |> Enum.frequencies()
        executed = gos |> Enum.map(&Map.get(starts, &1, :unknown)) |> Enum.frequencies()

        (Map.keys(started) ++ Map.keys(executed))
        |> Enum.uniq()
        |> Enum.map(&{&1, Map.get(started, &1, 0), Map.get(executed, &1, 0)})
    end
  end

  defp mean([]), do: 0
  defp mean(xs), do: round(Enum.sum(xs) / length(xs))

  defp health(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e.health
  end

  defp now, do: System.monotonic_time(:millisecond)
end
