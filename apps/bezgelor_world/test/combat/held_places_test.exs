defmodule BezgelorWorld.Combat.HeldPlacesTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx), do: [{:spawn, creature_id, position, tag: creature_id, level: 50, faction: 691}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Combat.HeldPlacesTest do
  @moduledoc """
  The damage value of every dungeon, adventure, expedition, raid and world boss (`BezgelorWorld.Script.HeldHazards`,
  `held_attacks.json`; "One damage value for each place" in docs/design/designed-values.md): each is the full damage, and a
  lower one lowers all that its place deals, and that place alone.
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag timeout: 300_000

  alias BezgelorData.Store
  alias BezgelorWorld.Combat.HeldPlacesTest.Spawner
  alias BezgelorWorld.Script.{Encounter, EncounterSpec, HeldHazards}
  alias BezgelorWorld.Script.HeldHazards.Index
  alias BezgelorWorld.Scripts.BossKit
  alias BezgelorWorld.Spell.{DamageCalculator, Unit}

  # Spell4Effects types that hurt: Damage and Transference; Heal.
  @damage [8, 5]
  @heal 10
  @victim %{type: :player, level: 50, health: 46_000, max_health: 46_000, shield: 0, max_shield: 0, properties: %{}}

  @list :bezgelor_data |> Application.app_dir("priv/data/held_attacks.json") |> File.read!() |> Jason.decode!()
  # The documents alone.
  @document %{places: %{}, bosses: %{}}

  test "every dungeon, adventure, expedition, raid and world boss has its value, and every value is the full damage" do
    worlds = for doc <- BezgelorData.Instances.all(), doc["kind"] in ~w(dungeon adventure expedition raid), doc["encounters"] not in [nil, []], do: doc["world_id"]
    assert Enum.sort(Map.keys(HeldHazards.all().places)) == Enum.sort(worlds)
    for {world, value} <- HeldHazards.all().places, do: assert(value == %{normal: 1.0, veteran: 1.0}, "#{world}")

    bosses = for b <- BezgelorData.Instances.world_bosses(), e <- b["encounters"], do: e["creature_id"]["normal"]
    assert Enum.sort(Map.keys(HeldHazards.all().bosses)) == Enum.sort(bosses)
    for {id, value} <- HeldHazards.all().bosses, do: assert(value == 1.0, "#{id}")
  end

  test "no encounter deals less than the full damage: not by its own scale, nor by one it throws or an enrage or a phase sets" do
    low = for s <- all_specs(HeldHazards.all()), kind <- [:own, :thrown, :set], x <- scales(s, kind), x < 1.0, do: {s.name, s.difficulty, kind, x}
    assert low == []
  end

  test "a lower value lowers all that its place or boss deals at that difficulty, and nothing else" do
    whole = all_specs(@document)

    for {held, mine?, share} <- [
          {%{places: %{1263 => %{normal: 0.5, veteran: 1.0}}, bosses: %{}}, &in_world?(&1, 1263), %{"normal" => 0.5, "veteran" => 1.0}},
          {%{places: %{1462 => %{normal: 1.0, veteran: 0.25}}, bosses: %{}}, &in_world?(&1, 1462), %{"normal" => 1.0, "veteran" => 0.25}},
          {%{places: %{}, bosses: %{24_740 => 0.4}}, fn {_source, s} -> 24_740 in s.creature_ids end, %{"normal" => 0.4, "veteran" => 1.0}}
        ] do
      specs = all_specs(held)
      assert length(specs) == length(whole)
      sources = sources(held)
      assert Enum.any?(sources, mine?)

      for {{_, now} = found, {_, full}} <- Enum.zip(sources, sources(@document)) do
        x = if mine?.(found), do: share[now.difficulty], else: 1.0
        for kind <- [:thrown, :set], do: assert(scales(now, kind) == Enum.map(scales(full, kind), &(&1 * x)), "#{now.name} #{kind}")
        assert (own(now) || 1.0) == (own(full) || 1.0) * x, now.name
        assert levels(now) == levels(full)
      end
    end
  end

  test "in a zone a lowered creature's every hit is its share of the full one" do
    # One creature of each place and the bosses, the one with the most attacks.
    chosen =
      for {_key, specs} <- Enum.group_by(sources(@document), fn {source, s} -> if source, do: hd(String.split(source, "#")), else: s.creature_id end, &elem(&1, 1)),
          s = Enum.max_by(Enum.filter(specs, &(&1.difficulty == "normal")), fn s -> s |> spells() |> Enum.map(&length(hurting(&1))) |> Enum.sum() end, fn -> nil end),
          uniq: true,
          do: put_in(s.tuning["normal"], Map.merge(%{health: nil}, Map.put(s.tuning["normal"] || %{}, :damage_scale, 1.0)))

    chosen = Enum.uniq_by(chosen, & &1.creature_id)
    assert length(chosen) > 25
    lowered = creatures(for s <- chosen, do: put_in(s.tuning["normal"].damage_scale, 0.3))
    full = creatures(chosen)

    for %{creature_id: id} = spec <- chosen do
      hits = fn creatures -> for s <- spells(spec), do: {s, rows(Unit.from_creature(creatures[id]), s)} end

      # (some of its spells hurt nobody)
      for {{s, now}, {s, then}} <- Enum.zip(hits.(lowered), hits.(full)), {{{effect, type}, x}, {{effect, type}, y}} <- Enum.zip(now, then), type in 1..3, y > 100 do
        assert_in_delta x, y * 0.3, 1.0, "#{spec.name} (#{id}): #{s}, effect #{effect}"
      end
    end
  end

  test "no single attack keeps less than the full damage" do
    assert @list["limits"] == []
    assert Index.attacks(@list) == %{}
  end

  test "a single attack's share lowers that attack alone" do
    # (the list has none: the Levian Bay Warbot's Liquefy as an example, its ground and the burn it leaves)
    limit = %{
      "world_id" => 1387,
      "creature_id" => 25_992,
      "spells" => [58_593, 46_670],
      "scale" => 0.5
    }

    lifted = Index.attacks(%{@list | "limits" => [limit]})
    assert lifted == %{25_992 => %{58_593 => 0.5, 46_670 => 0.5}}
    free = creatures(Map.keys(lifted))

    for {id, attacks} <- lifted do
      unit = Map.put(Unit.from_creature(free[id]), :held_attacks, nil)
      held = %{unit | held_attacks: attacks}

      for {spell, scale} <- attacks, e <- hurting(spell) do
        full = DamageCalculator.base_value(unit, @victim, e)
        assert_in_delta DamageCalculator.base_value(held, @victim, e), full * scale, 0.01, "#{id}: #{spell}"
        # another attack of the same creature, and a heal of the same spell
        assert DamageCalculator.base_value(held, @victim, %{e | spellId: 1}) == DamageCalculator.base_value(unit, @victim, %{e | spellId: 1})
        assert DamageCalculator.base_value(held, @victim, Map.put(e, :effectType, @heal)) == DamageCalculator.base_value(unit, @victim, Map.put(e, :effectType, @heal))
      end
    end
  end

  test "a limit is the share of the full damage an attack keeps, whatever its place's or boss's value is" do
    limit = fn world, creature, scale -> %{"world_id" => world, "creature_id" => creature, "spells" => [100, 101], "scale" => scale} end

    list = %{
      "places" => [%{"world_id" => 1, "normal" => 0.5, "veteran" => 1.0}, %{"world_id" => 2, "normal" => 0.08, "veteran" => 1.0}],
      "bosses" => [%{"creature_id" => 30, "adds" => [31], "normal" => 0.4}],
      # (a place that hits at half: a fifth of the full damage is two fifths of what is left)
      "limits" => [limit.(1, 11, 0.2), limit.(2, 20, 0.2), limit.(3, 31, 0.2), limit.(3, 41, 0.2)]
    }

    assert Index.attacks(list) == %{11 => %{100 => 0.4, 101 => 0.4}, 31 => %{100 => 0.5, 101 => 0.5}, 41 => %{100 => 0.2, 101 => 0.2}}
  end

  # What a script deals by itself names the spell it stands for, by which a share is found: {boss, spell with the damage row}.
  @script_hits [{56_829, 82_938}, {56_829, 82_917}, {26_732, 83_070}, {26_190, 66_459}, {53_918, 69_993}, {43_506, 82_698}]

  test "a hit a script deals goes by the same shares" do
    root = Path.expand("../../lib/bezgelor_world/scripts", __DIR__)
    named = for file <- Path.wildcard(Path.join(root, "*.ex")), [_, spell] <- Regex.scan(~r/power:? \{(\d\d_\d\d\d), /, File.read!(file)), do: spell |> String.replace("_", "") |> String.to_integer()
    assert Enum.sort(named) == @script_hits |> Enum.map(&elem(&1, 1)) |> Enum.sort()

    specs = all_specs(HeldHazards.all())
    bosses = creatures(for {id, _} <- @script_hits, uniq: true, do: Enum.find(specs, &(&1.creature_id == id)))

    for {id, spell} <- @script_hits do
      guid = bosses[id].entity.guid
      ctx = %{owner: guid, z: %{zone_creatures: %{creatures: %{guid => bosses[id]}}}}
      # (none of them keeps a share: a boss hits with all he has)
      assert (HeldHazards.attacks(id, 0) || %{})[spell] == nil
      assert BossKit.raw_damage(ctx, {spell, 4.0}) == BossKit.raw_damage(ctx, 4.0)
      assert BossKit.raw_damage(ctx, 4.0) > 0
    end
  end

  test "a world boss's adds get his value: no script writes a number of its own" do
    for {id, value} <- HeldHazards.all().bosses, do: assert(HeldHazards.adds(id) == value)
    assert HeldHazards.adds(1) == 1.0

    root = Path.expand("../../lib/bezgelor_world/scripts", __DIR__)
    set = for file <- Path.wildcard(Path.join(root, "*.ex")), [_, value] <- Regex.scan(~r/^  @add_scale (.*)$/m, File.read!(file)), do: value
    assert length(set) == 10
    for value <- set, do: assert(value =~ ~r/^BezgelorWorld\.Script\.HeldHazards\.adds\([\d_]+\)$/, value)
  end

  # -- the encounters ----------------------------------------------------------------------------------------

  defp all_specs(held), do: Enum.map(sources(held), &elem(&1, 1))

  # `{"<document>#<encounter>", encounter}`; a world boss's has no document name.
  defp sources(held), do: EncounterSpec.load_instance_encounters(held) ++ Enum.map(EncounterSpec.load_world_bosses(held), fn {_slug, b} -> {nil, b.encounter} end)

  defp in_world?({nil, _spec}, _world), do: false

  defp in_world?({source, _spec}, world) do
    slug = Enum.find_value(@list["places"], &(&1["world_id"] == world && &1["slug"]))
    String.starts_with?(source, (BezgelorData.Instances.source_file(slug) || "#{slug}.json") <> "#")
  end

  defp own(s), do: s.tuning[s.difficulty][:damage_scale]
  defp levels(s), do: for(a <- s.abilities, a.hazard, do: {a.name, a.hazard.level})

  defp scales(s, :own), do: Enum.filter([own(s)], &is_number/1)
  # (one without a scale of its own throws at 1.0)
  defp scales(s, :thrown), do: for(%{hazard: %{damage_scale: x}} <- s.abilities, do: x || 1.0)

  defp scales(s, :set) do
    lists = [s.on_spawn, s.on_aggro, s.on_reset, s.on_death, (s.enrage && s.enrage.actions) || []]
    lists = lists ++ Enum.map(s.phases, & &1.on_enter) ++ Enum.flat_map(s.abilities, &[&1.actions, (&1.after_cast && &1.after_cast.actions) || []])
    for {:set_damage_scale, _who, x} <- Enum.concat(lists), do: x
  end

  # -- the zone ----------------------------------------------------------------------------------------------

  # Each of these creatures (its encounter, or its id when it has none) in one zone on normal, 40 m from the next, none of
  # them doing anything by itself: its state by Creature2 id.
  defp creatures(specs) do
    scripts = for %{} = s <- specs, do: {:creature, [s.creature_id], Encounter, %{s | on_spawn: [], on_aggro: [], aggressive: false, stationary: true}}
    {world, instance} = zone = start_zone(scripts: [{:map, :all, Spawner, nil} | scripts], instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []})
    ids = Enum.map(specs, &if(is_map(&1), do: &1.creature_id, else: &1))
    for {id, n} <- Enum.with_index(ids), do: Instance.scripts(zone, {:signal_maps, :spawn, {id, {40.0 * n, 0.0, 0.0}}})
    # (an encounter's scale is an action of its script's first hook; 1.0 is none)
    scaled = for %{creature_id: id} = s <- specs, scales(s, :own) not in [[], [1.0]], do: id
    found = fn -> for {_guid, c} <- :sys.get_state(Instance.via_tuple(world, instance)).zone_creatures.creatures, into: %{}, do: {c.entity.creature_id, c} end
    ready? = fn all -> Enum.all?(ids, &is_map_key(all, &1)) and Enum.all?(scaled, &is_map_key(Map.get(all[&1].entity, :properties) || %{}, 141)) end
    assert eventually(fn -> ready?.(found.()) end, 20_000), "not all of them are ready: #{inspect(script_errors(zone), limit: 3)}"
    found.()
  end

  # What it casts and swings by itself, and what those set off.
  defp spells(spec) do
    set_off(for(a <- spec.abilities, a.hazard == nil, s <- List.wrap(a.spell4_id), do: s) ++ List.wrap(spec.auto_attack))
  end

  defp set_off(spells, depth \\ 0) do
    for id <- spells, is_integer(id), s <- [id | if(depth < 3, do: set_off(proxies(id), depth + 1), else: [])], uniq: true, do: s
  end

  defp proxies(id), do: for(%{effectType: 26, dataBits00: to} <- Store.get_spell4_effects(id), is_integer(to) and to > 0, do: to)

  defp hurting(spell), do: Enum.filter(Store.get_spell4_effects(spell), &(Map.get(&1, :effectType) in @damage))
  defp rows(unit, spell), do: for(e <- hurting(spell), do: {{Map.get(e, :ID) || Map.get(e, :id), Map.get(e, :damageType) || 0}, DamageCalculator.base_value(unit, @victim, e)})
end
