defmodule BezgelorWorld.Combat.DamageScaleRetailTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  # A map script the test signals to spawn one hostile creature at a level.
  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Combat.DamageScaleRetailTest do
  @moduledoc """
  Measures what a boss deals with the encounter `damage_scale` of its data file, in a real zone instance (ScriptCase):
  spawn one boss of each kind of content (dungeon, adventure, expedition, world boss), pull it, keep only the attack
  being measured, and read the player's health every 10 ms. Prints each hit, with the document's own scale (1.0, the
  retail formula unscaled) and, for one of each kind that is held (`Script.HeldHazards`), with the scale the server uses:
  those hits are about 12.5 times (world bosses about 2.9 times) smaller, as they were before the documents said 1.0.

  The player has no armor or shield, so a hit is the formula's number before mitigation (creature level x Group /
  Prime tier x GameFormula 1266, times the spell's coefficient).

      mix test test/combat/damage_scale_retail_test.exs
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Combat.DamageScaleRetailTest.Spawner
  alias BezgelorWorld.Script.{Encounter, EncounterSpec, HeldHazards}

  @hp 50_000_000
  @boss_at {0.0, 0.0, 0.0}
  @player_at {2.0, 0.0, 0.0}

  # No place, boss or attack held: the documents' own scales.
  @document %{places: %{}, bosses: %{}, hazards: %{}}

  # {label, creature, level, abilities kept (none: the auto attack alone), auto attack?, difficulty}
  @cases [
    {"dungeon: Stormtalon's Lair, Blade-Wind the Invoker", 17_160, 20, [], true, :normal},
    {"dungeon: Ruins of Kel Voreth, Grond the Corpsemaker (Headbutt)", 32_534, 25, ["Headbutt"], true, :normal},
    {"adventure: Crimelords of Whitevale, Bad Cop Skarn (Flash Bang, Electrocute)", 68_151, 40, ["Flash Bang", "Electrocute"], true, :normal},
    {"expedition: Space Madness, Inferno Intensity", 46_889, 32, [], true, :normal},
    {"world boss: Metal Maw", 24_740, 50, [], true, :normal},
    {"veteran hazard: Skullcano, Mordechai Redmoon's Molten Gold", 24_895, 50, ["Molten Gold"], false, :veteran}
  ]

  for {label, creature_id, level, keep, auto?, difficulty} <- @cases do
    test label do
      hits = measure(@document, unquote(creature_id), unquote(level), unquote(label), unquote(keep), unquote(auto?), unquote(difficulty), 10_000)
      assert hits != [], "#{unquote(label)}: no hit in 10 s"
    end
  end

  # {the case, what the hits were lowered to before, the abilities compared}. Skarn's Flash Bang alone: an Electrocute tick that
  # lands within the same 10 ms is read as one larger hit with it. Electrocute has a test of its own below.
  @held [
    {17_160, 0.08, []},
    {68_151, 0.08, ["Flash Bang"]},
    {24_740, 0.35, []},
    {24_895, 0.08, ["Molten Gold"]}
  ]

  for {creature_id, before, keep} <- @held, {label, ^creature_id, level, _keep, auto?, difficulty} <- @cases do
    @tag timeout: 120_000
    test "as held: " <> label do
      # (abilities without the auto attack: one that lands within the same 10 ms as an ability's hit is read as one larger hit)
      auto? = unquote(auto? and keep == [])
      run = fn held -> measure(held, unquote(creature_id), unquote(level), unquote(label), unquote(keep), auto?, unquote(difficulty), 10_000) end
      {full, held} = {run.(@document), run.(HeldHazards.all())}
      assert full != [] and held != []
      # (a hit varies from 95 to 103 %, so two averages of one attack's hits are never more than 8.5 % apart)
      ratio = average(held) / average(full)
      wanted = if held?(unquote(creature_id)), do: unquote(before), else: ratio
      assert_in_delta ratio, wanted, wanted * 0.12
    end
  end

  # Each cast of 77206 raises Skarn's technology damage by 2.5 % (row 201055, property 142). That is added to the lowered scale
  # and not lowered itself, so Electrocute's later ticks deal about 10 % of the full damage: only the first, which lands before
  # it, is compared.
  test "as held: Bad Cop Skarn's first Electrocute tick" do
    {label, creature_id, level, _keep, _auto?, difficulty} = List.keyfind(@cases, 68_151, 1)
    first = fn held -> List.first(measure(held, creature_id, level, label, ["Electrocute"], false, difficulty, 2_000)) end
    {full, held} = {first.(@document), first.(HeldHazards.all())}
    assert full && held, "no tick in 2 s"
    # (one tick of each: 95 to 103 %, so at most 8.5 % apart)
    wanted = if held?(creature_id), do: 0.08, else: held / full
    assert_in_delta held / full, wanted, wanted * 0.12
  end

  # Is what this creature deals here on the list still?
  defp held?(creature_id) do
    %{places: places, bosses: bosses} = HeldHazards.all()
    is_map_key(bosses, creature_id) or is_map_key(places, %{68_151 => 1323, 24_895 => 1263}[creature_id])
  end

  # The raids keep their own scale (docs/design/designed-values.md); everything else deals the formula's damage. The attacks
  # held at an old scale are on one list, not in these documents (`Script.HeldHazards`; held_places_test.exs).
  # The measurements above only print, so this is what fails when a scale below 1.0 comes back.
  @raids ~w(datascape genetic-archives initialization-core-y83 redmoon-terror)

  test "no encounter, trash kit or hazard outside the raids is scaled below the retail formula" do
    files =
      :bezgelor_data
      |> Application.app_dir("priv/data/instances/*.json")
      |> Path.wildcard()
      |> Enum.reject(&(Path.basename(&1, ".json") in @raids))

    assert length(files) > 10

    low =
      for file <- files,
          scale <- file |> File.read!() |> Jason.decode!() |> damage_scales(),
          scale < 1.0,
          do: {Path.basename(file), scale}

    assert low == []
  end

  # Every number under a `damage_scale` key, a map of difficulties included.
  defp damage_scales(%{} = map) do
    Enum.flat_map(map, fn
      {"damage_scale", scale} when is_number(scale) -> [scale]
      {"damage_scale", %{} = by_difficulty} -> Enum.filter(Map.values(by_difficulty), &is_number/1)
      {_key, value} -> damage_scales(value)
    end)
  end

  defp damage_scales(list) when is_list(list), do: Enum.flat_map(list, &damage_scales/1)
  defp damage_scales(_value), do: []

  # -- helpers ---------------------------------------------------------------------------------------------

  # The boss's encounter spec as its document has it, under `held`, with only the abilities in `keep` (each first after 500 ms,
  # then every 4 s, one that leaves a field behind only once: the ticks of two fields fall together or apart by chance; in every
  # phase: Redmoon's Molten Gold belongs to his later phases, which the test never reaches) and
  # the auto attack on or off. A bespoke module's spec runs on the generic runner: the test
  # measures the tuning, not the boss's script.
  defp spec(held, creature_id, keep, auto?) do
    specs = Enum.map(EncounterSpec.load_instance_encounters(held), &elem(&1, 1)) ++ Enum.map(EncounterSpec.load_world_bosses(held), fn {_slug, b} -> b.encounter end)
    spec = Enum.find(specs, &(&1.creature_id == creature_id)) || flunk("no encounter of #{creature_id}")

    abilities =
      spec.abilities
      |> Enum.filter(&(&1.name in keep))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: 500 + i * 1_500, every_ms: if(a.hazard, do: 60_000, else: 4_000), jitter_ms: 0, phases: nil} end)

    auto = if auto?, do: spec.auto_attack || true, else: false
    %{spec | abilities: abilities, auto_attack: auto, stationary: true}
  end

  # Spawn the boss in an instance of `difficulty`, pull it, read the player's health every 10 ms for `ms`; print and
  # return the hits.
  defp measure(held, creature_id, level, label, keep, auto?, difficulty, ms) do
    spec = spec(held, creature_id, keep, auto?)

    zone =
      start_zone(
        scripts: [{:map, :all, Spawner, nil}, {:creature, [creature_id], Encounter, spec}],
        instance: %{kind: :dungeon, owner: nil, difficulty: if(difficulty == :veteran, do: 1, else: 0), defeated: []}
      )

    player = enter(zone, connection(), position: @player_at, health: @hp, luck: false, character: [level: level])
    # Entering sets the health from the character (a level 40 player: 8,000, felled by one retail hit); the
    # measurement needs a player who outlasts every hit. And one who is never hit critically (BaseAvoidCritChance, 105): a boss
    # crits for 1.3 to 1.5 times the hit now and then, and a crit in one of two runs would pass for another damage scale.
    :ok = Instance.update_entity(zone, player, &(%{&1 | health: @hp, max_health: @hp} |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 105 => 1.0})))
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, @boss_at, level}})

    boss = eventually(fn -> List.first(creatures_of(zone, creature_id, @boss_at, 5.0)) end, 3_000)
    assert boss, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    # The pull. A boss that saw the player first is fighting already, and Redmoon's fight opens with a phase that
    # refuses damage: a refused hit is then as good as a landed one.
    pull = damage(zone, boss.entity.guid, player, 1)
    assert match?({:ok, :damaged, _}, pull) or pull == {:error, :invulnerable}, "the pull: #{inspect(pull)}"

    t0 = now()
    {hits, casts} = sample(zone, player, health(zone, player), t0, t0 + ms, {[], []})
    report(label, scale(spec, keep, difficulty), hits, casts)
    diagnose(zone, boss)
    Enum.map(hits, &elem(&1, 1))
  end

  # The scale the data gives: the hazard's for a kept ability with one, else the tuning's at the difficulty.
  defp scale(spec, keep, difficulty) do
    hazard = Enum.find_value(spec.abilities, fn a -> a.name in keep and a.hazard && Map.get(a.hazard, :damage_scale) end)
    hazard || spec |> Map.get(:tuning, %{}) |> Map.get(Atom.to_string(difficulty), %{}) |> Map.get(:damage_scale)
  end

  # Every 10 ms: the player's health (a drop is a hit) and the spells started meanwhile (ServerSpellStart packets to
  # the player's connection), so each hit can be matched to the cast just before it.
  defp sample(zone, player, last, t0, deadline, {hits, casts}) do
    if now() >= deadline do
      {Enum.reverse(hits), Enum.reverse(casts)}
    else
      Process.sleep(10)
      casts = Enum.reduce(spell_starts(), casts, fn id, acc -> [{now() - t0, id} | acc] end)
      current = health(zone, player)
      hits = if current < last, do: [{now() - t0, last - current} | hits], else: hits
      sample(zone, player, current, t0, deadline, {hits, casts})
    end
  end

  # The Spell4 ids of the ServerSpellStart packets waiting in the mailbox; other packets are dropped.
  defp spell_starts do
    receive do
      {:sent, :server_spell_start, data, _verdict} -> [spell_start_id(data) | spell_starts()]
      {:sent, _op, _data, _verdict} -> spell_starts()
    after
      0 -> []
    end
  end

  # ServerSpellStart: the cast's server unique id (32 bits), then the Spell4 id (18 bits).
  defp spell_start_id(data) do
    {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)
    spell4_id
  end

  defp report(label, scale, hits, casts) do
    amounts = Enum.map(hits, &elem(&1, 1))

    IO.puts("""

    #{label} (damage_scale #{inspect(scale)}): #{length(hits)} hits, min #{Enum.min(amounts, fn -> 0 end)}, \
    max #{Enum.max(amounts, fn -> 0 end)}, mean #{mean(amounts)}
      hits:  #{Enum.map_join(hits, "  ", fn {t, d} -> "#{t}ms:#{d}" end)}
      casts: #{Enum.map_join(casts, "  ", fn {t, id} -> "#{t}ms:#{id}" end)}\
    """)
  end

  # What the zone's scripts did (casts, errors): tells a boss that never attacked from one that missed.
  defp diagnose(zone, boss) do
    IO.puts("  boss #{inspect(boss.entity.guid)} level #{inspect(boss.entity.level)} health #{inspect(boss.entity.health)}")
    IO.puts("  script errors: #{inspect(script_errors(zone), limit: 5)}")
    IO.puts("  last actions: #{inspect(Enum.take(actions(zone), -12), limit: 40)}")
  end

  defp average(xs), do: Enum.sum(xs) / length(xs)

  defp mean([]), do: 0
  defp mean(xs), do: round(Enum.sum(xs) / length(xs))

  defp health(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e.health
  end

  defp now, do: System.monotonic_time(:millisecond)
end
