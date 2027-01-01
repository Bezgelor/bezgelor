defmodule BezgelorWorld.Combat.HeldPlacesTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx), do: [{:spawn, creature_id, position, tag: creature_id, level: 50, faction: 691}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Combat.HeldPlacesTest do
  @moduledoc """
  What is still held at the damage scale it had before its document said 1.0 (`BezgelorWorld.Script.HeldHazards`,
  `held_attacks.json`; "Attacks held at the old damage scale" in docs/design/designed-values.md). The old scales are written
  down here, as they stood in the documents before, so that a held place is compared with them and not with the list.
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag timeout: 300_000

  alias BezgelorData.Store
  alias BezgelorWorld.Combat.HeldPlacesTest.Spawner
  alias BezgelorWorld.Script.{Encounter, EncounterSpec, HeldHazards}
  alias BezgelorWorld.Script.HeldHazards.Index
  alias BezgelorWorld.Scripts.BossKit
  alias BezgelorWorld.Spell.{DamageCalculator, Unit}

  # The old scales, one for every encounter of a place (or the boss) that names one of that kind. own: the creature's own
  # damage on normal. thrown: a spell thrown from a unit, {normal, veteran}. set: an enrage's or a phase's, {normal, veteran}.
  # nil: no encounter names one.
  @before %{
    {:world, 1149} => %{own: 0.08, thrown: {0.08, nil}, set: {0.24, nil}},
    {:world, 1181} => %{own: 0.08, thrown: {0.08, nil}, set: nil},
    {:world, 1233} => %{own: 0.08, thrown: {0.08, 0.08}, set: nil},
    {:world, 1263} => %{own: 0.08, thrown: {0.08, 0.08}, set: nil},
    {:world, 1271} => %{own: 0.08, thrown: nil, set: {0.12, 1.5}},
    {:world, 1323} => %{own: 0.08, thrown: {0.08, 0.08}, set: nil},
    {:world, 1393} => %{own: 0.08, thrown: {0.08, 0.08}, set: nil},
    {:world, 1627} => %{own: 0.08, thrown: {0.08, 0.08}, set: nil},
    {:world, 2149} => %{own: 0.08, thrown: {0.08, 0.08}, set: nil},
    {:world, 2183} => %{own: 0.08, thrown: {0.08, 0.08}, set: nil},
    {:world, 2188} => %{own: 0.08, thrown: {0.08, 0.08}, set: nil},
    {:world, 2980} => %{own: 0.08, thrown: {0.08, nil}, set: {0.24, nil}},
    {:world, 3176} => %{own: 0.08, thrown: {0.08, nil}, set: nil},
    {:boss, 17_160} => %{own: 0.08, thrown: nil, set: nil},
    {:boss, 17_163} => %{own: 0.08, thrown: nil, set: nil},
    {:boss, 17_166} => %{own: 0.05, thrown: nil, set: nil},
    {:boss, 24_474} => %{own: 0.08, thrown: nil, set: nil},
    {:boss, 33_361} => %{own: 0.08, thrown: nil, set: nil},
    {:boss, 24_740} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 26_190} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 26_732} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 29_688} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 30_921} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 33_734} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 43_506} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 44_195} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 44_661} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 53_918} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 56_829} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 70_445} => %{own: 0.35, thrown: nil, set: nil},
    {:boss, 71_731} => %{own: 0.35, thrown: nil, set: nil}
  }

  # The creatures of a held place that had the full damage before: no hold is on them, nor on their veteran creature
  # (Laveka the Dark-Hearted, 24488, threw at 1.0 on veteran as 34551 too).
  @full_before %{
    1149 => [17_824, 17_857, 17_929, 17_954, 19_115, 50_465, 50_466, 50_676],
    1263 => [24_488],
    3176 => [68_326]
  }

  # Dungeons use full damage independently of whether a group has cleared them.
  @dungeons [{:world, 1263}, {:world, 1271}, {:world, 2980},
             {:boss, 17_160}, {:boss, 17_163}, {:boss, 17_166}, {:boss, 24_474}, {:boss, 33_361}]
  @played %{}

  # Spell4Effects types that hurt: Damage and Transference; Heal.
  @damage [8, 5]
  @heal 10
  @victim %{type: :player, level: 50, health: 46_000, max_health: 46_000, shield: 0, max_shield: 0, properties: %{}}

  @list :bezgelor_data |> Application.app_dir("priv/data/held_attacks.json") |> File.read!() |> Jason.decode!()
  # The list with every place and boss off it: what is left are the single attacks and the thrown spells.
  @lifted %{places: %{}, bosses: %{}, hazards: Index.hazards(@list)}

  # (the tag: to try the tests with a place taken off the list by hand)
  @tag :held_list
  test "outside dungeons, every place and boss is held until its fight has been played" do
    held = Enum.map(HeldHazards.all().places, fn {world, _} -> {:world, world} end) ++ Enum.map(HeldHazards.all().bosses, fn {id, _} -> {:boss, id} end)
    assert Enum.sort(held ++ @dungeons ++ Map.keys(@played)) == Enum.sort(Map.keys(@before))
    for {_key, page} <- @played, do: assert(File.exists?(Path.expand("../../../../#{page}", __DIR__)), page)
  end

  test "dungeons and raids have no place, boss, hazard or individual attack reductions" do
    instances = for doc <- BezgelorData.Instances.all(), doc["kind"] in ["dungeon", "raid"], do: doc
    assert length(instances) >= 10
    worlds = Enum.map(instances, & &1["world_id"])
    by_file = Enum.group_by(EncounterSpec.load_instance_encounters(), fn {source, _} -> hd(String.split(source, "#")) end, &elem(&1, 1))

    for %{"world_id" => world, "slug" => slug} <- instances do
      refute held?({:world, world}), "held world #{world}"
      encounters = Map.fetch!(by_file, BezgelorData.Instances.source_file(slug) || "#{slug}.json")
      for spec <- encounters do
        for id <- spec.creature_ids do
          assert HeldHazards.adds(id) == 1.0, "held boss #{id}"
          refute HeldHazards.attacks(id, 0), "held attack for #{id}"
        end

        for kind <- [:own, :thrown, :set], scale <- scales(spec, kind) do
          assert scale >= 1.0, "#{world}: #{kind} scaled to #{scale}"
        end
      end
    end

    refute Enum.any?(@list["attacks"], &(&1["world_id"] in worlds))
    refute HeldHazards.held?(38_567)
  end

  test "a held place's and boss's encounters carry the old scales, on normal and on veteran" do
    for {key, before} <- @before, held?(key) do
      specs = specs(key, HeldHazards.all())
      assert specs != [], inspect(key)

      for {kind, d} <- [own: 0, thrown: 0, thrown: 1, set: 0, set: 1] do
        found = for s <- specs, s.difficulty == Enum.at(["normal", "veteran"], d), x <- scales(s, kind), uniq: true, do: Float.round(x, 6)
        assert found == List.wrap(old(before[kind], d)), "#{inspect(key)}, #{kind}, difficulty #{d}: #{inspect(found)}"
      end
    end
  end

  test "the creatures of a held place that had the full damage keep it" do
    for {world, ids} <- @full_before, held?({:world, world}) do
      assert Enum.sort(HeldHazards.all().places[world].except) == ids

      for id <- ids, held <- [HeldHazards.all(), %{@lifted | hazards: %{}}], s <- all_specs(held), id in s.creature_ids, kind <- [:own, :thrown, :set], x <- scales(s, kind) do
        assert x >= 1.0 or thrown_and_listed?(s, kind), "#{world}, #{id}: #{kind} #{x}"
      end
    end
  end

  test "off the list a place has its document's 1.0, except for the thrown spells on it, and no unit's level is touched" do
    for {key, before} <- @before, s <- specs(key, @lifted) do
      if s.difficulty == "normal" and before.own, do: for(x <- scales(s, :own), do: assert(x == 1.0, "#{inspect(key)} #{s.name}"))
      for x <- scales(s, :set), do: assert(x > 1.0, "#{inspect(key)} #{s.name}")

      for %{hazard: %{damage_scale: x}} = a when is_number(x) <- s.abilities do
        wanted = @lifted.hazards[a.spell4_id] || @lifted.hazards[a.veteran_spell4_id] || 1.0
        assert x == wanted, "#{inspect(key)} #{s.name}: #{a.name}"
      end
    end

    levels = fn held -> for s <- all_specs(held), a <- s.abilities, a.hazard, do: {s.creature_id, a.name, a.hazard.level} end
    assert levels.(HeldHazards.all()) == levels.(%{places: %{}, bosses: %{}, hazards: %{}})
  end

  test "in a zone a held creature's every hit is the number it was with the old scale, and what its place lowers it by" do
    # One creature of each place, and the bosses. (own: its document's scale is what is tried)
    chosen =
      for {{type, id} = key, before} <- @before, held?(key) do
        # (of a place, the one with the most attacks)
        spec = for(s <- specs(key, HeldHazards.all()), scales(s, :own) != [], do: s) |> Enum.max_by(fn s -> s |> spells() |> Enum.map(&length(hurting(&1))) |> Enum.sum() end)
        if type == :boss, do: assert(spec.creature_id == id)
        {spec, before.own}
      end

    held = creatures(for {s, _} <- chosen, do: s)
    old = creatures(for {s, x} <- chosen, do: put_in(s.tuning["normal"].damage_scale, x))
    full = creatures(for {s, _} <- chosen, do: put_in(s.tuning["normal"].damage_scale, 1.0))

    for {%{creature_id: id} = spec, scale} <- chosen do
      hits = fn creatures -> for s <- spells(spec), do: {s, rows(Unit.from_creature(creatures[id]), s)} end
      assert hits.(held) == hits.(old), "#{spec.name} (#{id})"

      # (some of its spells hurt nobody)
      for {{s, now}, {s, then}} <- Enum.zip(hits.(held), hits.(full)), {{{effect, type}, x}, {{effect, type}, y}} <- Enum.zip(now, then), type in 1..3, y > 100 do
        assert_in_delta x, y * scale, 1.0, "#{spec.name} (#{id}): #{s}, effect #{effect}"
      end

      assert Enum.any?(hits.(full), fn {_, rows} -> Enum.any?(rows, fn {_, y} -> y > 100 end) end), "#{spec.name} (#{id}) hurts nobody"
    end
  end

  test "a single held attack counts only once its place or boss is off the list, and lowers that attack alone" do
    lifted = Index.attacks(%{@list | "places" => [], "bosses" => []})
    assert length(@list["attacks"]) == 40

    for a <- @list["attacks"], spell <- a["spells"] do
      assert lifted[a["creature_id"]][spell] == a["scale"]
      whole? = held?({:world, a["world_id"]}) or Enum.any?(@list["bosses"], &(a["creature_id"] in [&1["creature_id"] | &1["adds"]]))
      assert (HeldHazards.attacks(a["creature_id"], 0) || %{})[spell] == if(whole?, do: nil, else: a["scale"])
      assert HeldHazards.attacks(a["creature_id"], 1) == nil
      assert HeldHazards.attacks(a["creature_id"], nil) == HeldHazards.attacks(a["creature_id"], 0)
    end

    # (a creature without an encounter as well: a boss's add)
    specs = all_specs(%{@lifted | hazards: %{}})
    free = creatures(for id <- Map.keys(lifted), do: Enum.find(specs, &(&1.creature_id == id and &1.difficulty == "normal")) || id)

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

  # What a script deals by itself names the spell it stands for, by which it is held: {boss, spell with the damage row}.
  @script_hits [{56_829, 82_938}, {56_829, 82_917}, {26_732, 83_070}, {26_190, 66_459}, {53_918, 69_993}, {43_506, 82_698}]

  test "a hit a script deals goes by the same list" do
    lifted = Index.attacks(%{@list | "places" => [], "bosses" => []})
    root = Path.expand("../../lib/bezgelor_world/scripts", __DIR__)
    named = for file <- Path.wildcard(Path.join(root, "*.ex")), [_, spell] <- Regex.scan(~r/power:? \{(\d\d_\d\d\d), /, File.read!(file)), do: spell |> String.replace("_", "") |> String.to_integer()
    assert Enum.sort(named) == @script_hits |> Enum.map(&elem(&1, 1)) |> Enum.sort()

    specs = all_specs(HeldHazards.all())
    bosses = creatures(for {id, _} <- @script_hits, uniq: true, do: Enum.find(specs, &(&1.creature_id == id)))

    for {id, spell} <- @script_hits do
      assert is_number(lifted[id][spell]), "#{id}: #{spell} is not on the list"
      guid = bosses[id].entity.guid
      ctx = %{owner: guid, z: %{zone_creatures: %{creatures: %{guid => bosses[id]}}}}
      scale = (HeldHazards.attacks(id, 0) || %{})[spell] || 1.0
      assert_in_delta BossKit.raw_damage(ctx, {spell, 4.0}), BossKit.raw_damage(ctx, 4.0) * scale, 1.0
      assert BossKit.raw_damage(ctx, {1, 4.0}) == BossKit.raw_damage(ctx, 4.0)
    end
  end

  test "a held world boss's adds get his scale: no script writes a number of its own" do
    for {{:boss, id}, %{own: scale}} <- @before, held?({:boss, id}), do: assert(HeldHazards.adds(id) == scale)
    assert HeldHazards.adds(1) == 1.0

    root = Path.expand("../../lib/bezgelor_world/scripts", __DIR__)
    set = for file <- Path.wildcard(Path.join(root, "*.ex")), [_, value] <- Regex.scan(~r/^  @add_scale (.*)$/m, File.read!(file)), do: value
    assert length(set) == 10
    for value <- set, do: assert(value =~ ~r/^BezgelorWorld\.Script\.HeldHazards\.adds\([\d_]+\)$/, value)
  end

  # -- the encounters ----------------------------------------------------------------------------------------

  defp held?({:world, id}), do: is_map_key(HeldHazards.all().places, id)
  defp held?({:boss, id}), do: is_map_key(HeldHazards.all().bosses, id)

  defp old({normal, veteran}, d), do: elem({normal, veteran}, d)
  defp old(scale, _d), do: scale

  defp all_specs(held) do
    Enum.map(EncounterSpec.load_instance_encounters(held), &elem(&1, 1)) ++ Enum.map(EncounterSpec.load_world_bosses(held), fn {_slug, b} -> b.encounter end)
  end

  # A place's encounters that had a scale (`"<document>#<encounter>"` names its document), or a boss's.
  defp specs({:world, world}, held) do
    slug = Enum.find_value(@list["places"], &(&1["world_id"] == world && &1["slug"])) || Enum.find_value(BezgelorData.Instances.all(), &(&1["world_id"] == world && &1["slug"]))
    file = (BezgelorData.Instances.source_file(slug) || "#{slug}.json") <> "#"
    except = Map.get(@full_before, world, [])
    for {source, s} <- EncounterSpec.load_instance_encounters(held), String.starts_with?(source, file), not Enum.any?(s.creature_ids, &(&1 in except)), do: s
  end

  defp specs({:boss, id}, held), do: for(s <- all_specs(held), id in s.creature_ids, do: s)

  defp scales(%{difficulty: "normal"} = s, :own), do: Enum.filter([s.tuning["normal"][:damage_scale]], &is_number/1)
  defp scales(_s, :own), do: []
  defp scales(s, :thrown), do: for(%{hazard: %{damage_scale: x}} <- s.abilities, is_number(x), do: x)

  defp scales(s, :set) do
    lists = [s.on_spawn, s.on_aggro, s.on_reset, s.on_death, (s.enrage && s.enrage.actions) || []]
    lists = lists ++ Enum.map(s.phases, & &1.on_enter) ++ Enum.flat_map(s.abilities, &[&1.actions, (&1.after_cast && &1.after_cast.actions) || []])
    for {:set_damage_scale, _who, x} <- Enum.concat(lists), do: x
  end

  defp thrown_and_listed?(s, :thrown), do: Enum.any?(s.abilities, &(&1.hazard && is_map_key(@lifted.hazards, &1.spell4_id)))
  defp thrown_and_listed?(_s, _kind), do: false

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
