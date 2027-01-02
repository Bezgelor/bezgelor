defmodule BezgelorWorld.Quest.PrimalEnergyCoreBuffsTest do
  @moduledoc """
  The spell a primal energy core of Farside puts on who does its step (`BezgelorWorld.Scripts.PrimalEnergyCores`), as
  recordings of the live game show it: Geo-Analysis (https://www.youtube.com/watch?v=swK4CKh8wYY&t=1086s), Bio-Analysis
  (&t=1864s), Hydro-Analysis (https://www.youtube.com/watch?v=4euUaA8luac&t=258s), Terra- and Aqua-Injection
  (https://www.youtube.com/watch?v=WGG_5i44250&t=562s, &t=1181s).
  Where the step is done: `BezgelorWorld.Quest.PrimalEnergyCoresTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode

  # A zone of world 1421 can take minutes to load on a loaded machine.
  @moduletag timeout: 300_000

  # quest => {the core's marker (WorldLocation2), its spell, how long the spell lasts}
  @cores %{
    7918 => {30_515, 41_305, 600_000},
    7993 => {32_050, 41_305, 600_000},
    7920 => {30_516, 41_306, 600_000},
    7995 => {32_051, 41_306, 600_000},
    7921 => {31_123, 41_308, 300_000},
    7996 => {32_052, 41_308, 300_000}
  }
  @spells [41_305, 41_306, 41_308]
  @script "PrimalEnergyCores"

  setup do
    # The scripts the registry binds, as on a live server.
    zone =
      start_zone(
        world_id: 1421,
        instance_id: 880_000 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  # A player of `quest` outside the core, with its steps at `objectives`.
  defp player(zone, quest, objectives) do
    id = 87_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: at(quest, 20.0),
        character: [level: 29],
        health: 50_000
      )

    %{id: id, guid: guid, quest: quest, zone: zone}
  end

  defp at(quest, metres) do
    {marker, _spell, _ms} = @cores[quest]
    {:ok, l} = Store.get_world_location(marker)
    {l.position0 + metres, l.position1 + 0.3, l.position2}
  end

  defp go(p, metres), do: Instance.player_moved(p.zone, p.guid, at(p.quest, metres), nil)
  defp auras(p), do: Instance.spell_state(p.zone, p.guid).auras
  defp core_auras(p), do: for(%{spell4_id: id} <- auras(p), id in @spells, do: id)

  # (the zone answers first, so the move before it has been judged)
  defp progress(p) do
    _ = auras(p)
    MemoryStore.dump(p.id).quests[p.quest].objectives
  end

  defp kill(p), do: Instance.death_admin(p.zone, p.guid, :kill)

  # A stun (CCState 0) of a minute.
  defp stun(%{zone: {world, instance}, guid: guid}) do
    now = System.monotonic_time(:millisecond)
    id = System.unique_integer([:positive])

    aura = %{
      effect_unique_id: id,
      effect_id: 1,
      spell4_id: 30_436,
      type: 17,
      cc_state: 0,
      caster_guid: guid,
      cast_id: 1,
      cast_key: {guid, 1},
      stacks: 1,
      duration: 60_000,
      expires_at: now + 60_000
    }

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
      update_in(
        state.player_info[guid],
        &Map.update(&1, :auras, %{id => aura}, fn auras -> Map.put(auras, id, aura) end)
      )
    end)
  end

  # Whether the player's global cooldown runs, as after an ability they press.
  defp global_cooldown?(%{zone: {world, instance}, guid: guid}) do
    state = Instance.via_tuple(world, instance) |> GenServer.whereis() |> :sys.get_state()
    Caster.global_cooldown_until(state.player_info[guid].caster) != nil
  end

  # The casts of the cores' spells by `p`, from the packets of a zone that has answered since.
  defp casts(p) do
    for {:server_spell_start, data} <- packets_so_far(p.zone, p.guid),
        %{spell4_id: id, caster_id: caster} = SpellPacketDecode.start(data),
        id in @spells and caster == p.guid,
        do: id
  end

  test "each core puts its spell on who does the step, once, and the step is done with it", %{
    zone: zone
  } do
    for {quest, {_marker, spell, lasts}} <- @cores do
      p = player(zone, quest, [1, 0, 0])
      go(p, 9.5)
      assert casts(p) == [], "#{quest}: cast on the way"
      refute global_cooldown?(p)

      go(p, 1.0)
      assert casts(p) == [spell], "#{quest}"
      assert global_cooldown?(p), "#{quest}: no global cooldown"
      assert progress(p) == [1, 1, 0]

      assert eventually(fn -> core_auras(p) == [spell] end, 6_000),
             "#{quest}: #{inspect(auras(p))}"

      [%{remaining_ms: left}] = auras(p)
      assert left > lasts - 10_000 and left <= lasts, "#{quest}: #{left} ms left of #{lasts}"

      # Out of the core and in again: the step is done, and nothing is cast.
      go(p, 20.0)
      go(p, 1.0)
      assert casts(p) == [], "#{quest}: cast again"

      # (every connection of the test writes to it: who stays would see the next one's cast too)
      Instance.leave(zone, p.guid)
    end

    assert script_errors(zone) == []
  end

  test "the steps before and after it put nothing on the player, nor does coming back with it done",
       %{zone: zone} do
    for {quest, objectives} <- [{7918, [0, 0, 0]}, {7996, [1, 1, 0]}] do
      p = player(zone, quest, objectives)
      view = %{guid: p.guid, type: :player, position: at(quest, 20.0), level: 29, faction: 167}

      for index <- [0, 2],
          do: trigger(zone, @script, :on_objective_update, [view, quest, index, 1])

      # (a step set back to nothing, as a quest taken anew)
      trigger(zone, @script, :on_objective_update, [view, quest, 1, 0])

      go(p, 1.0)
      assert casts(p) == [], "#{quest}"
      assert progress(p) == objectives
    end
  end

  test "of two players with the quest only the one in the core gets it", %{zone: zone} do
    [inside, outside] = for _ <- 1..2, do: player(zone, 7921, [1, 0, 0])
    go(outside, 9.5)
    go(inside, 1.0)

    assert eventually(fn -> core_auras(inside) == [41_308] end, 6_000)
    assert progress(inside) == [1, 1, 0]
    assert core_auras(outside) == []
    assert progress(outside) == [1, 0, 0]
  end

  test "the step counts when the cast is refused, and a dead player gets neither", %{zone: zone} do
    # A stun refuses the spell (Spell4CCConditions 1).
    stunned = player(zone, 7920, [1, 0, 0])
    stun(stunned)
    go(stunned, 1.0)
    assert progress(stunned) == [1, 1, 0]
    assert casts(stunned) == []

    # Dead: what moves is the ghost, which does no step.
    dead = player(zone, 7920, [1, 0, 0])
    kill(dead)
    go(dead, 1.0)
    assert progress(dead) == [1, 0, 0]
    assert casts(dead) == []
    trigger(zone, @script, :on_objective_update, [%{guid: dead.guid, type: :player}, 7920, 1, 1])
    assert casts(dead) == []
    assert script_errors(zone) == []
  end
end
