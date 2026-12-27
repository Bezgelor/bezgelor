defmodule BezgelorWorld.Quest.GarbageCollectionTest do
  @moduledoc """
  "Rig dead Corrupted Cankertails to explode" (Garbage Collection, 7669 for the Dominion, 8059 for the Exiles; GitHub
  #923, report 3574). A player finished it by killing living ones. The giver asks for more: "Kill scrab and inject
  their corpses with this." The killed one's body becomes the unit to rig (Creature2 39225,
  `BezgelorWorld.Scripts.RiggedCankertails`), with its own activate spell (41350 "Planting Explosives", a
  ClientSideInteraction). Both quests are played here on foot; the rules and the blast are in
  `garbage_collection_blast_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.RiggedCankertails

  @moduletag timeout: 600_000

  @living 37_965
  @body 39_225
  # The smaller dead ones that lie about the battlefield.
  @lying 39_197
  @planting 41_350
  @accepted 1
  @achieved 2
  @completed 3
  @goal 14

  @dominion 166
  @exile 167

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # {quest, faction, giver, where the giver stands, the middle of the battlefield}
  for {quest, faction, giver, at, field} <- [
        {7669, @dominion, 38_705, {2766.8, -1007.7, 383.8}, {3200.0, -953.0, 430.0}},
        {8059, @exile, 40_166, {932.9, -924.5, 64.5}, {740.0, -925.0, 165.0}}
      ] do
    @quest quest
    @faction faction
    @giver giver
    @at at
    @field field

    test "#{quest} on foot from its giver over the battlefield to the call that takes it in", %{
      id: id
    } do
      zone =
        start_zone(
          world_id: 1061,
          instance_id: 880_000 + System.unique_integer([:positive]),
          load_timeout: 120_000,
          scripts: [{:map, 1061, RiggedCankertails, nil}]
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: beside(@at),
          health: 50_000_000,
          character: [level: 50, faction_id: @faction]
        )

      assert [giver | _] = creatures_of(zone, @giver, @at, 10.0)
      Instance.entity_interact(zone, guid, giver.entity.guid)
      Instance.quest_accept(zone, guid, @quest)

      assert eventually(fn -> state(id, @quest) == @accepted end, 3_000),
             "quest #{@quest} was not taken"

      # Five living ones: killed, then their bodies.
      living = Enum.take(near(zone, @living, @field), 5)
      assert length(living) == 5

      {here, _rigged} =
        Enum.reduce(living, {beside(@at), []}, fn unit, {from, rigged} ->
          count = progress(id, @quest)
          target = Instance.get_creature(zone, unit.entity.guid)
          to = beside(target.entity.position)
          walk(zone, guid, from, to)
          assert {:ok, :killed, _} = damage(zone, unit.entity.guid, guid, 100_000_000)
          assert progress(id, @quest) == count
          body = await_body(zone, target.entity.position, rigged)
          rig(zone, guid, id, @quest, body)
          {beside(body.entity.position), [body.entity.guid | rigged]}
        end)

      # The rest with those that lie there.
      lying = Enum.take(near(zone, @lying, @field), @goal - 5)
      assert length(lying) == @goal - 5

      Enum.reduce(lying, here, fn unit, from ->
        to = beside(unit.entity.position)
        walk(zone, guid, from, to)
        rig(zone, guid, id, @quest, unit)
        to
      end)

      assert progress(id, @quest) == [@goal]
      assert state(id, @quest) == @achieved

      # "Report to ... via your datachron"
      Instance.quest_complete(zone, guid, @quest, 0, true)

      assert eventually(fn -> state(id, @quest) == @completed end, 3_000),
             "quest #{@quest} was not taken in"

      assert script_errors(zone) == []
    end
  end

  # -- steps ---------------------------------------------------------------------------------------------------

  # The body the kill left. (Those in `rigged` lie there until they blow up.)
  defp await_body(zone, at, rigged) do
    find = fn -> Enum.find(creatures_of(zone, @body, at, 10.0), &(&1.entity.guid not in rigged)) end
    body = eventually(find, RiggedCankertails.turn_ms() + 5_000)
    assert body, "the kill left no body"
    body
  end

  # The press opens the interaction of the unit's spell; the client answers that it started (3) and succeeded (1).
  defp rig(zone, guid, id, quest, %{entity: %{guid: unit, position: at}}, tries \\ 6) do
    [before] = progress(id, quest)
    move(zone, guid, beside(at))
    flush()
    Instance.activate_unit(zone, guid, unit)

    counted? =
      case planting_started(System.monotonic_time(:millisecond) + 1_500) do
        nil ->
          false

        cast_id ->
          Instance.client_side_interaction(zone, guid, cast_id, 3)
          Instance.client_side_interaction(zone, guid, cast_id, 1)
          eventually(fn -> progress(id, quest) == [before + 1] end, 5_000)
      end

    cond do
      counted? -> :ok
      # The global cooldown of the one before.
      tries > 1 -> rig(zone, guid, id, quest, %{entity: %{guid: unit, position: at}}, tries - 1)
      true -> flunk("rigging #{unit} at #{inspect(at)} counts nothing for #{quest}")
    end
  end

  # ServerSpellStart: the cast's id (32 bits), then the Spell4 id (18).
  defp planting_started(deadline) do
    receive do
      {:sent, :server_spell_start, packet, _verdict} ->
        {:ok, cast_id, reader} = PacketReader.read_uint32(PacketReader.new(packet))
        {:ok, spell, _} = PacketReader.read_bits(reader, 18)
        if spell == @planting, do: cast_id, else: planting_started(deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> nil
    end
  end

  defp flush do
    receive do
      _ -> flush()
    after
      0 -> :ok
    end
  end

  # -- the player's quest --------------------------------------------------------------------------------------

  defp saved(id, quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{}
  defp progress(id, quest), do: saved(id, quest)[:objectives]
  defp state(id, quest), do: saved(id, quest)[:state]

  # -- places --------------------------------------------------------------------------------------------------

  defp near(zone, creature, at),
    do:
      zone |> creatures_of(creature, at, 400.0) |> Enum.sort_by(&distance(&1.entity.position, at))

  defp beside({x, y, z}), do: {x + 2.0, y, z}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
    :ok
  end

  defp walk(zone, guid, {x1, y1, z1} = from, {x2, y2, z2} = to) do
    steps = max(ceil(distance(from, to) / 3.0), 1)

    for i <- 1..steps, f = i / steps do
      move(zone, guid, {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f})
    end

    :ok
  end
end
