defmodule BezgelorWorld.Zone.CreatureTemplatesTest do
  @moduledoc """
  The creatures one spawn call builds from data share their templates: one per Creature2 id and
  level. Each creature still gets what the per-creature build gave it (that build is kept here,
  `PerCreature`, as it was before the templates were shared): the same template apart from its
  display_info, which is now 0, and the same display and outfit, drawn in the same order. The last
  tests show that nothing reads a creature template's level or display_info after spawn.
  """
  use ExUnit.Case, async: true

  defmodule PerCreature do
    @moduledoc false
    # The template each spawn built for itself before templates were shared (Zone.Creatures
    # get_creature_template/2 and build_template_from_data/3), as the reference.

    alias BezgelorCore.CreatureTemplate

    def template(creature_id, spawn_def) do
      case CreatureTemplate.get(creature_id) do
        nil ->
          case BezgelorData.get_creature(creature_id) do
            {:ok, creature_data} ->
              build_template_from_data(creature_id, creature_data, spawn_def)

            :error ->
              {:error, :template_not_found}
          end

        template ->
          display_info =
            if spawn_def[:display_info] && spawn_def.display_info > 0,
              do: spawn_def.display_info,
              else: template.display_info

          {:ok, template, display_info, spawn_def[:outfit_info] || 0}
      end
    end

    defp build_template_from_data(creature_id, creature_data, spawn_def) do
      tier_id = Map.get(creature_data, :tier_id, 1)
      difficulty_id = Map.get(creature_data, :difficulty_id, 1)
      level = BezgelorWorld.CreatureProperties.level(creature_id) || tier_to_level(tier_id)
      {damage_min, damage_max} = calculate_damage(level, difficulty_id)
      ai_type = archetype_to_ai_type(Map.get(creature_data, :archetype_id, 0))

      template = %CreatureTemplate{
        id: creature_id,
        name: get_creature_name(creature_data),
        level: level,
        max_health: calculate_max_health(tier_id, difficulty_id, level),
        faction: :hostile,
        display_info:
          BezgelorData.Store.display_info_for_group(
            Map.get(creature_data, :display_group_id, 0),
            :rand.uniform()
          ),
        ai_type: ai_type,
        aggro_range: if(ai_type == :aggressive, do: 15.0, else: 0.0),
        leash_range: 40.0,
        respawn_time: 60_000,
        xp_reward: level * 10,
        loot_table_id: nil,
        damage_min: damage_min,
        damage_max: damage_max,
        attack_speed: 2000
      }

      display_info =
        if spawn_def[:display_info] && spawn_def.display_info > 0,
          do: spawn_def.display_info,
          else: template.display_info

      outfit_info =
        if spawn_def[:outfit_info] && spawn_def.outfit_info > 0,
          do: spawn_def.outfit_info,
          else:
            BezgelorData.Store.outfit_info_for_group(
              Map.get(creature_data, :outfit_group_id, 0),
              :rand.uniform()
            )

      {:ok, template, display_info, outfit_info}
    end

    defp get_creature_name(creature_data) do
      case BezgelorData.get_text(Map.get(creature_data, :name_text_id, 0)) do
        # (the client's plural markup goes: "a name has no markup" below)
        {:ok, text} -> BezgelorData.Names.text(creature_data.name_text_id) || text
        :error -> "Creature #{Map.get(creature_data, :id, 0)}"
      end
    end

    defp tier_to_level(tier_id) do
      case tier_id do
        1 -> Enum.random(1..10)
        2 -> Enum.random(10..20)
        3 -> Enum.random(20..35)
        4 -> Enum.random(35..50)
        _ -> Enum.random(1..50)
      end
    end

    defp calculate_max_health(tier_id, difficulty_id, level) do
      tier_mult =
        case tier_id do
          2 -> 1.5
          3 -> 2.0
          4 -> 3.0
          _ -> 1.0
        end

      difficulty_mult =
        case difficulty_id do
          2 -> 2.0
          3 -> 5.0
          4 -> 10.0
          _ -> 1.0
        end

      round((50 + level * 20) * tier_mult * difficulty_mult)
    end

    defp calculate_damage(level, difficulty_id) do
      mult =
        case difficulty_id do
          2 -> 1.5
          3 -> 2.0
          4 -> 3.0
          _ -> 1.0
        end

      {round((5 + level) * mult), round((10 + level * 2) * mult)}
    end

    defp archetype_to_ai_type(30), do: :passive
    defp archetype_to_ai_type(31), do: :defensive
    defp archetype_to_ai_type(_), do: :aggressive
  end

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Zone.Creatures

  # Alizar, the open world with the most creatures.
  @world 51
  @seed {101, 202, 303}

  # The world's captured creature spawns, as the zone spawns them (without the units of an event
  # the server doesn't run, `spawn_from_definitions/2`).
  defp spawn_defs do
    {:ok, zone} = Store.get_creature_spawns(@world)

    Enum.reject(
      zone.creature_spawns,
      &BezgelorWorld.Zone.SceneProps.unrun_event?(Map.get(&1, :creature_id))
    )
  end

  defp spawn_seeded(defs, seed) do
    :rand.seed(:exsss, seed)
    Creatures.load_spawns(Creatures.new(@world), spawns: defs)
  end

  # The creatures in the order they were spawned (guids are handed out in order).
  defp in_spawn_order(cs), do: cs |> Creatures.list() |> Enum.sort_by(& &1.entity.guid)

  # Where they are read today. At spawn: a hardcoded test template's level and display
  # (`Creatures.spawn/3`, `get_creature_template/3`) and the level a spawn without a captured
  # Level stat gets. After spawn: only ServerEntityCreate's fallbacks, behind an entity level and
  # display that are always set ("the entity create packet does not depend on them"). Duel
  # flags build a template of their own.
  @known_reads [
    "bezgelor_protocol/lib/bezgelor_protocol/packets/world/server_entity_create.ex: level = entity.level || template.level || 1",
    "bezgelor_protocol/lib/bezgelor_protocol/packets/world/server_entity_create.ex: template.display_info && template.display_info > 0 -> template.display_info",
    "bezgelor_world/lib/bezgelor_world/zone/creatures.ex: display_info: template.display_info,",
    "bezgelor_world/lib/bezgelor_world/zone/creatures.ex: else: template.display_info",
    "bezgelor_world/lib/bezgelor_world/zone/creatures.ex: level = spawn_level(spawn_def, template.level)",
    "bezgelor_world/lib/bezgelor_world/zone/creatures.ex: level: template.level,",
    "bezgelor_world/lib/bezgelor_world/zone/duel_hooks.ex: template: %{id: creature_id, display_info: display_info, max_health: 1, level: 1},"
  ]

  describe "the creatures of one call share their templates" do
    test "one template per creature id and level, and the entity's name is the template's" do
      {_count, cs} = spawn_seeded(Enum.take(spawn_defs(), 5_000), @seed)

      groups =
        cs |> Creatures.list() |> Enum.group_by(&{&1.entity.creature_id, &1.template.level})

      assert Enum.any?(groups, fn {_, members} -> length(members) > 1 end)

      for {key, [first | rest]} <- groups, c <- [first | rest] do
        assert :erts_debug.same(c.template, first.template),
               "creature #{c.entity.guid} of #{inspect(key)} has a template of its own"

        assert :erts_debug.same(c.entity.name, c.template.name)
      end
    end
  end

  # "Lopp Groomsman{p:Lopp Groomsmen}": the name is the speaker of a chat line as it is.
  test "a name has no markup of the client's texts" do
    markup = ~r/\{[pP]:/
    defs = Enum.uniq_by(spawn_defs(), & &1.creature_id)

    assert Enum.any?(defs, fn d ->
             {:ok, creature} = BezgelorData.get_creature(d.creature_id)
             match?({:ok, _}, BezgelorData.get_text(creature.name_text_id)) and
               creature.name_text_id |> BezgelorData.get_text() |> elem(1) =~ markup
           end)

    {_count, cs} = spawn_seeded(defs, @seed)
    assert for(c <- Creatures.list(cs), c.entity.name =~ markup, do: c.entity.name) == []
  end

  describe "every creature gets what the per-creature build gave it" do
    test "for each of the world's captured spawns, with the same draws" do
      defs = spawn_defs()
      assert_as_per_creature(defs, @seed)
    end

    test "with other draws" do
      defs = Enum.take(spawn_defs(), 5_000)
      assert_as_per_creature(defs, {7, 77, 777})
      assert_as_per_creature(defs, {31_337, 1, 42})
    end
  end

  # Spawned in one call, each creature has the per-creature build's template (display_info 0), and
  # its entity has the display and outfit that build drew for it. The spawn path draws nothing else,
  # so reseeding :rand and building each spawn in turn gives each creature's draws.
  defp assert_as_per_creature(defs, seed) do
    {count, cs} = spawn_seeded(defs, seed)
    :rand.seed(:exsss, seed)

    expected =
      for d <- defs,
          {:ok, template, display, outfit} <- [PerCreature.template(d.creature_id, d)],
          do: {d, template, display, outfit}

    assert count == length(expected)
    creatures = in_spawn_order(cs)
    assert length(creatures) == count

    for {c, {d, template, display, outfit}} <- Enum.zip(creatures, expected) do
      assert c.entity.creature_id == d.creature_id
      assert c.template == %{template | display_info: 0}, "creature #{d.creature_id}"
      assert c.entity.display_info == display, "creature #{d.creature_id}"
      assert c.entity.outfit_info == outfit, "creature #{d.creature_id}"
    end
  end

  describe "nothing reads a creature template's level or display_info after spawn" do
    test "the entity create packet does not depend on them" do
      # Captured spawns name their display; the same spawns without one (as designed and script
      # spawns can be) take the one drawn from the creature's display group.
      defs = Enum.take(spawn_defs(), 2_500)
      {_count, cs} = spawn_seeded(defs ++ Enum.map(defs, &Map.delete(&1, :display_info)), @seed)

      creatures = Creatures.list(cs)
      assert Enum.any?(creatures, &(&1.entity.display_info > 0))

      for c <- creatures do
        # A read would put the atom in the packet (an atom is greater than any number).
        poisoned = %{c | template: %{c.template | level: :not_read, display_info: :not_read}}

        if c.entity.display_info > 0 do
          assert packet(poisoned) == packet(c), "creature #{c.entity.creature_id}"
        else
          # No display of its own and none drawn (a creature with no display group): the packet
          # falls back to the template's display_info, which is 0 here as the draw it held was.
          assert c.template.display_info == 0
          poisoned = put_in(poisoned.template.display_info, 0)
          assert packet(poisoned) == packet(c), "creature #{c.entity.creature_id}"
        end
      end
    end

    test "no code reads them outside spawning" do
      apps = Path.expand("../../../..", __DIR__)

      reads =
        apps
        |> Path.join("*/lib/**/*.ex")
        |> Path.wildcard()
        |> Enum.flat_map(fn file ->
          file
          |> File.read!()
          |> String.split("\n")
          |> Enum.filter(&reads_template_level_or_display?/1)
          |> Enum.map(&"#{Path.relative_to(file, apps)}: #{String.trim(&1)}")
        end)
        |> Enum.sort()

      assert reads == Enum.sort(@known_reads),
             "a creature template's level or display_info is read in a new place " <>
               "(the shared template's display_info is 0; the spawn's display is the entity's):\n" <>
               Enum.join(reads -- @known_reads, "\n")
    end
  end

  # A line that reads `level` or `display_info` off something named template: a field access, a
  # map pattern or literal, or a Map/get_in call.
  defp reads_template_level_or_display?(line) do
    Regex.match?(
      ~r/\btemplate\s*\.\s*(level|display_info)\b|template:\s*%\{[^}]*\b(level|display_info):|Map\.(get|fetch!?)\([^)]*template[^)]*,\s*:(level|display_info)\b|get_in\([^)]*:template\s*,\s*:(level|display_info)\b/,
      line
    )
  end

  # The packet without its creation time.
  defp packet(creature_state),
    do: creature_state |> ServerEntityCreate.from_creature() |> Map.delete(:time)
end
