defmodule BezgelorWorld.Script.HycrestInsurrectionBossTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx), do: [{:spawn, creature_id, position, %{tag: :boss, level: level, faction: 691}}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.HycrestInsurrectionBossTest do
  @moduledoc """
  The bosses and mines of the Hycrest Insurrection run in a real zone with the client oracle on every packet: abilities (casts,
  hazards at the players, spawned adds), phases, the flight of Arsenax Severus in the ambush, the mines, the soft enrage, and
  the signals the stage scripts wait for. Cadences are shortened where a test would wait for them; spells, targets and
  thresholds are the data's.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{Encounter, EncounterSpec, Registry}
  alias BezgelorWorld.Script.HycrestInsurrectionBossTest.Spawner
  alias BezgelorWorld.Scripts.HycrestInsurrection.Mine

  @sturdy 1_000_000_000
  @boss_at {-2400.0, -925.0, -1500.0}

  defp spec_for(creature_id) do
    {_, spec} = Enum.find(EncounterSpec.load_instance_encounters(), fn {_, s} -> s.creature_id == creature_id end)
    spec
  end

  defp module_of(creature_id), do: Registry.lookup(:creature, creature_id) |> Enum.find_value(fn {m, _} -> if m in [Encounter, Mine], do: m end)

  # Every ability fast (`first`, `every`), the ones in `only` (or all), no auto-attack, standing still.
  defp fast(spec, opts \\ []) do
    only = Keyword.get(opts, :only)
    first = Keyword.get(opts, :first, 150)

    abilities =
      spec.abilities
      |> Enum.filter(&(only == nil or &1.name in only))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: first + i * Keyword.get(opts, :stagger, 0), every_ms: Keyword.get(opts, :every, 60_000), jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: false, stationary: true}
  end

  defp join(zone, position) do
    guid = enter(zone, connection(), position: position, character: %{level: 15})
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    guid
  end

  defp fight(creature_id, spec, extra \\ []) do
    zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [creature_id], module_of(creature_id), spec}] ++ extra)
    player = join(zone, {-2395.0, -925.0, -1500.0})
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, @boss_at, 15}})

    guid =
      eventually(
        fn ->
          case creatures_of(zone, creature_id, @boss_at, 5.0) do
            [c | _] -> c.entity.guid
            _ -> nil
          end
        end,
        3_000
      )

    assert guid, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    {zone, player, guid}
  end

  defp pull({zone, player, guid}) do
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    {zone, player, guid}
  end

  defp health_pct(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    damage(zone, guid, player, max(c.entity.health - target, 1))
  end

  defp casts(zone), do: for({_, {:cast, _, spell, _}} <- actions(zone), do: spell)
  defp spawned_ids(zone) do
    for {_, {:spawn, id, where, opts}} <- actions(zone), _ <- 1..if(is_list(where), do: length(where), else: opts_count(opts)), do: id
  end

  defp opts_count(opts) when is_map(opts), do: Map.get(opts, :count, 1)
  defp opts_count(opts), do: Keyword.get(opts, :count, 1)
  defp map_signals(zone), do: for({_, {:signal, :map, name, _}} <- actions(zone), do: name)

  defp cast_seen?(zone, spell), do: eventually(fn -> spell in casts(zone) end, 3_000)

  describe "Arsenax Severus" do
    test "Onslaught at the target; the Severus Special puts two Shatterforce Mines under way" do
      {zone, _player, _} = fight(17_928, fast(spec_for(17_928), only: ["Onslaught", "The Severus Special"], stagger: 200)) |> pull()
      assert cast_seen?(zone, 66_105)
      assert cast_seen?(zone, 26_839)
      assert eventually(fn -> Enum.count(spawned_ids(zone), &(&1 == 17_964)) >= 2 end, 3_000)
    end

    test "the ambush variant leaves at half his health: untouchable, the map script is told, and he is gone" do
      {zone, player, guid} = fight(48_373, fast(spec_for(48_373), only: ["Onslaught"])) |> pull()
      health_pct(zone, guid, player, 55)
      refute "arsenax_left" in map_signals(zone)
      health_pct(zone, guid, player, 49)
      assert eventually(fn -> "arsenax_left" in map_signals(zone) end, 3_000)
      assert Instance.get_creature(zone, guid).script_flags |> Map.get(:invulnerable, false)
      assert eventually(fn -> creatures_of(zone, 48_373, @boss_at, 50.0) |> Enum.filter(&(&1.ai.state != :dead)) == [] end, 6_000), "he did not leave"
    end

    test "the end boss does not leave: he is killed" do
      {zone, player, guid} = fight(17_928, fast(spec_for(17_928), only: ["Onslaught"])) |> pull()
      health_pct(zone, guid, player, 5)
      refute "arsenax_left" in map_signals(zone)
      damage(zone, guid, player, @sturdy)
      assert eventually(fn -> "arsenax_down" in map_signals(zone) end, 3_000)
    end

    test "the mines: a Shatterforce Mine explodes by itself after its fuse and a Land Mine when a player is close" do
      fuse = spec_for(17_964)
      {zone, _player, _} = fight(17_964, %{fuse | extra: put_in(fuse.extra, ["mine", "after_ms"], 300)})
      assert cast_seen?(zone, 26_842)

      land = spec_for(21_913)
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [21_913], Mine, land}])
      player = join(zone, {-2300.0, -925.0, -1300.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {21_913, {-2200.0, -925.0, -1300.0}, 15}})
      assert eventually(fn -> creatures_of(zone, 21_913, {-2200.0, -925.0, -1300.0}, 5.0) != [] end, 3_000)
      Process.sleep(1_200)
      refute 29_061 in casts(zone), "nobody is near"
      go_to = fn pos -> Instance.update_entity(zone, player, &%{&1 | position: pos}) end
      go_to.({-2198.0, -925.0, -1300.0})
      assert cast_seen?(zone, 29_061)
    end
  end

  describe "Major Rhadman" do
    test "the seals fall where the players stand: a Seal creature is spawned for each and casts its own spell" do
      {zone, _player, _} = fight(48_613, fast(spec_for(48_613), only: ["Seal of Blindness", "Seal of Disorientation", "Seal of Knockdown"], stagger: 150)) |> pull()
      assert eventually(fn -> Enum.all?([50_571, 50_574, 50_575], &(&1 in spawned_ids(zone))) end, 4_000), "seals: #{inspect(spawned_ids(zone))}"
      assert eventually(fn -> Enum.all?([48_823, 48_844, 48_846], &(&1 in casts(zone))) end, 4_000)
    end

    test "Precision Blast and Wild Barrage" do
      {zone, _player, _} = fight(48_613, fast(spec_for(48_613), only: ["Precision Blast", "Wild Barrage"], stagger: 150)) |> pull()
      assert cast_seen?(zone, 78_165) and cast_seen?(zone, 66_359)
    end
  end

  describe "the rest of the cast" do
    test "Lieutenant Feraakh: his claws and a Razordisk that blinds where a player stands" do
      for names <- [["Wallop", "Feet of Fury"], ["Slicing Arcs"], ["Slashing Strikes"], ["Unstable Razordisk Volley"]] do
        {zone, _player, _} = fight(48_617, fast(spec_for(48_617), only: names, stagger: 200)) |> pull()
        want = for n <- names, do: Enum.find(spec_for(48_617).abilities, &(&1.name == n)).spell4_id
        assert eventually(fn -> Enum.all?(want, &(&1 in casts(zone))) end, 6_000), "#{inspect(names)}: #{inspect(casts(zone))}"
        if "Unstable Razordisk Volley" in names, do: assert(51_200 in spawned_ids(zone))
      end
    end

    test "\"Twitchy\" Groo and Twilo Pim: shells, flechettes, mortar circles; Twilo drops Land Mines" do
      for {boss, names} <- [{23_503, ["Shell Storm", "Mortar Barrage"]}, {23_503, ["Electric Flechettes", "Longshot"]}, {48_778, ["Chain Lightning Shot", "Sticky Bomb"]}, {48_778, ["Suppressing Fire", "Land Mines"]}] do
        {zone, _p, _} = fight(boss, fast(spec_for(boss), only: names, stagger: 200)) |> pull()
        want = for n <- names, a = Enum.find(spec_for(boss).abilities, &(&1.name == n)), a.spell4_id, do: a.spell4_id
        assert eventually(fn -> Enum.all?(want, &(&1 in casts(zone))) end, 8_000), "#{inspect(names)}: #{inspect(casts(zone))}"
        if "Land Mines" in names, do: assert(eventually(fn -> Enum.count(spawned_ids(zone), &(&1 == 21_913)) >= 3 end, 3_000))
      end
    end

    test "the Field Intelligence Agent" do
      {zone, _p, _} = fight(18_445, fast(spec_for(18_445), stagger: 150)) |> pull()
      assert eventually(fn -> 66_275 in casts(zone) and 66_279 in casts(zone) end, 3_000)
    end
  end

  describe "the Suppressionbot Mk. II" do
    test "telegraphs all over the field" do
      for names <- [["Anti-Personnel Blast"], ["Suppressing Flames", "Carpet Bombing"], ["Eradicate"], ["Exterminate"], ["Drop-Off"]] do
        {zone, _player, _} = fight(50_758, fast(spec_for(50_758), only: names, stagger: 200)) |> pull()
        want = for n <- names, do: Enum.find(spec_for(50_758).abilities, &(&1.name == n)).spell4_id
        assert eventually(fn -> Enum.all?(want, &(&1 in casts(zone))) end, 8_000), "#{inspect(names)}: #{inspect(casts(zone))}"
      end
    end

    test "fights alone, without a second phase (retail video)" do
      {zone, player, guid} = fight(50_758, fast(spec_for(50_758), only: ["Drop-Off"], first: 3_600_000)) |> pull()
      health_pct(zone, guid, player, 60)
      health_pct(zone, guid, player, 30)
      Process.sleep(500)
      refute 53_908 in spawned_ids(zone)
      refute 50_775 in spawned_ids(zone)
    end
  end

  describe "the soft enrage" do
    test "after the time the boss's damage scale triples" do
      spec = fast(spec_for(48_613), only: ["Precision Blast"])
      spec = %{spec | enrage: %{spec.enrage | after_ms: 300}}
      {zone, _p, _} = fight(48_613, spec) |> pull()
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:set_damage_scale, :self, x}} when x > 0.2, &1)) end, 3_000)
    end
  end
end
