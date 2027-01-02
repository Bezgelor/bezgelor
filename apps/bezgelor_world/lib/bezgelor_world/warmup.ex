defmodule BezgelorWorld.Warmup do
  @moduledoc """
  Builds, at start-up and off the zones, the lookup tables that are otherwise built by the first
  message that needs them.

  Each of these reads a client table whole (the 66,000 Spell4 rows, the 273,000 Spell4Effect
  rows, the creatures, the quests) or a data file (the 10 MB of loot tables) and keeps what it
  makes in `:persistent_term`. Left lazy, the
  first zone to need one pays for it inside its own process, and every message behind waits: a
  zone's first enter, quest accept or class pet cast after a restart took 0.3 to 3 s
  (production 2026-12-09, zone `[ZoneSlow]` lines of 534, 719, 946, 1,020 and 1,254 ms), against
  a few tens of ms afterwards.

  `run/0` is called from `BezgelorWorld.Application`'s start-up task, after the tables it needs
  are loaded. A step that raises is logged and skipped (its table is then built lazily, as
  before); it never stops the others. The objective rules, the faction table, the live
  events' quests, challenges, quest step forms and quest tags are built before the zones start
  (`BezgelorWorld.StartUp`) and are steps here too, so a run without it builds them; after it they are kept
  and a step costs nothing.
  """

  require Logger

  # The two tables a first spell cast and a first zone entry wait for come first: the activate spells (every
  # Creature2 row, about a second in a zone: the Spellslinger's Gate cast took 656 ms in production) and the
  # quest step forms (every Spell4Effect row, 66 to 150 ms). The lists from the designed spawns on took 50 to
  # 370 ms each when nothing had built them; a list that takes less stays lazy.
  @steps [
    {:activate_spells, &BezgelorWorld.Spell.AuraEffects.activate_spells/0},
    {:step_forms, &BezgelorWorld.Quest.StepForms.rules/0},
    {:pets, &BezgelorWorld.Zone.Pets.warm/0},
    {:quest_abilities, &BezgelorWorld.Quest.Abilities.warm/0},
    {:live_event_auras, &BezgelorWorld.Zone.LiveEventAuras.spells/0},
    {:objective_rules, &BezgelorWorld.Quest.ObjectiveRules.warm/0},
    {:kill_clusters, &BezgelorWorld.Quest.KillClusters.warm/0},
    {:checklist_index, &BezgelorWorld.Quest.ChecklistIndex.objective_keys/0},
    {:scan_steps, &BezgelorWorld.Quest.ScanSteps.all/0},
    {:tag_auras, &BezgelorWorld.Quest.TagAuras.givers/0},
    {:starter_items, &BezgelorWorld.Quest.StarterItems.by_quest/0},
    {:communicator, &BezgelorWorld.Quest.Communicator.warm/0},
    {:live_event_quests, &BezgelorWorld.Quest.LiveEventGivers.warm/0},
    {:faction_group_creatures, &BezgelorWorld.Quest.Relations.warm_faction_groups/0},
    {:designed_calls, &BezgelorWorld.Quest.DesignedCalls.all/0},
    {:challenge, &BezgelorWorld.Challenge.warm/0},
    {:faction, &BezgelorWorld.Faction.warm/0},
    {:bind_points, &BezgelorWorld.BindPoint.all/0},
    {:creature_combat, &BezgelorWorld.Zone.CreatureCombat.warm/0},
    {:settler_structures, &BezgelorWorld.Path.SettlerStructures.warm/0},
    {:loot, &BezgelorData.Loot.families/0},
    {:expedition_loot, &BezgelorData.ExpeditionLoot.warm/0},
    {:dungeon_loot, &BezgelorData.DungeonLoot.warm/0},
    {:creature_abilities, &BezgelorData.CreatureAbilities.index/0},
    {:creature_data, &__MODULE__.creature_data/0},
    {:persistent_buffs, &BezgelorWorld.Spell.CarriedBuffs.check_data/0},
    {:designed_spawns, &BezgelorWorld.DesignedSpawns.all/0},
    {:harvest_tools, &BezgelorWorld.Harvest.Tools.warm/0},
    {:quest_salvage, &BezgelorWorld.Crafting.QuestSalvage.warm/0},
    {:combat_training_room, &BezgelorWorld.Scripts.CombatTrainingRoom.warm/0},
    {:instances, &BezgelorData.Instances.warm/0},
    {:teleport_shortcuts, &BezgelorWorld.TeleportShortcuts.warm/0},
    {:next_quests, &BezgelorWorld.NextQuests.warm/0}
  ]

  @doc false
  # The creature files read from JSON at the first use: ambient emotes, visual effects, respawn
  # times, unit flags and the unit name groups.
  def creature_data do
    BezgelorData.AmbientEmotes.all()
    BezgelorData.CreatureVisualEffects.all()
    BezgelorData.CreatureRespawns.all()
    BezgelorData.UnitFlags.all()
    BezgelorData.UnitNameGroups.members()
    BezgelorData.UnitNameGroups.stand_ins()
    :ok
  end

  @doc "The steps, in the order `run/0` takes them: `[{name, fun}]`."
  @spec steps() :: [{atom(), (-> term())}]
  def steps, do: @steps

  @doc "Run every step; returns `[{name, milliseconds}]` and logs the total."
  @spec run() :: [{atom(), non_neg_integer()}]
  def run do
    timings =
      for {name, fun} <- @steps do
        {us, _} =
          :timer.tc(fn ->
            try do
              fun.()
            rescue
              error -> Logger.warning("[Warmup] #{name} failed: #{Exception.message(error)}")
            catch
              kind, reason ->
                Logger.warning("[Warmup] #{name} failed: #{inspect({kind, reason})}")
            end
          end)

        {name, div(us, 1_000)}
      end

    Logger.info(
      "[Warmup] lookup tables built in #{timings |> Enum.map(&elem(&1, 1)) |> Enum.sum()} ms: " <>
        Enum.map_join(timings, ", ", fn {name, ms} -> "#{name} #{ms}" end)
    )

    timings
  end
end
