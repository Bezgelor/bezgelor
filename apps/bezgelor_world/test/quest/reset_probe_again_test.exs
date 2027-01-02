defmodule BezgelorWorld.Quest.ResetProbeAgainTest do
  @moduledoc """
  GitHub #2762 (reports 3314, 3328, 3460): in "Restore Default Settings" (6647, objective 11555) the quest's spell,
  Spell4 35436 "Eldan Reset", often could not be cast at a Hijacked Eldan Probe 31474. Its rows are a Knockdown that
  lasts until it is removed and a DespawnUnit 4 s later, and it wants a target that is not under it (Prerequisite
  11558). A probe that came back after its reset still had the Knockdown of its earlier life, so it could never be
  reset again, only killed.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore

  @quest 6647
  @reset 35_436
  @probe 31_474
  # The middle of the patrol path (spline 9632) of a captured probe: all of it is within 20 m.
  @cave {-835.0, -642.0, -3457.0}

  setup do
    ids = for _ <- 1..2, do: 88_000 + System.unique_integer([:positive])
    for id <- ids, do: MemoryStore.reset(id)
    on_exit(fn -> for id <- ids, do: MemoryStore.reset(id) end)
    {:ok, ids: ids}
  end

  test "the spell's Knockdown has no end, and the spell wants a target without it" do
    knockdown = Enum.find(Store.get_spell4_effects(@reset), &(&1.effectType == 4))
    assert Map.get(knockdown, :durationTime, 0) == 0
    assert BezgelorWorld.Spell.AuraEffects.lasting?(knockdown)

    refute BezgelorWorld.Spell.Prerequisite.met?(11_558, %{auras: [@reset]})
    assert BezgelorWorld.Spell.Prerequisite.met?(11_558, %{auras: []})
  end

  test "a probe that was reset and came back can be reset again", %{ids: [first, second]} do
    zone = start_zone(world_id: 22, instance_id: 864_000 + System.unique_integer([:positive]))
    {world_id, instance_id} = zone
    [probe | _] = creatures_of(zone, @probe, @cave, 30.0)
    probe = probe.entity.guid

    guid = in_cave(zone, first)
    Instance.cast_spell(zone, guid, %{spell4_id: @reset, target_id: probe, client_cast_id: 1})
    assert eventually(fn -> progress(first) == 1 end, 5_000), "the first reset did not count"

    assert eventually(fn -> Instance.get_creature(zone, probe)[:despawned] end, 12_000),
           "the probe stayed"

    # (its respawn timer, without the wait)
    send(GenServer.whereis(Instance.via_tuple(world_id, instance_id)), {:respawn_creature, probe})
    assert eventually(fn -> not Instance.get_creature(zone, probe)[:despawned] end, 2_000)

    # Another player, whose spell is not on cooldown.
    guid = in_cave(zone, second)
    Instance.cast_spell(zone, guid, %{spell4_id: @reset, target_id: probe, client_cast_id: 2})

    assert eventually(fn -> progress(second) == 1 end, 5_000),
           "the probe could not be reset a second time"
  end

  defp in_cave(zone, id) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    enter(zone, connection(),
      id: id,
      position: @cave,
      health: 100_000,
      character: [level: 15, faction_id: 166]
    )
  end

  defp progress(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) || [0]) |> hd()
end
