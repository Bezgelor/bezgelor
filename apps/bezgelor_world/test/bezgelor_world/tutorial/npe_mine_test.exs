defmodule BezgelorWorld.Tutorial.NpeMineTest do
  @moduledoc """
  The Explosive Sim-Mines of The Face of the Enemy (10524, Dominion lane; owner report 2026-10-20: no
  animation while arming them, and they vanish instead of exploding), in the New Player Experience's zone
  instance with the tutorial map script and the mines' unit data (`new-player-experience.json`, `units`):

    * using a mine casts its activate spell, Dismantle Explosive Mine (85452, 2 s): the player's own client
      object is confirmed (ServerSpellConfirmCast with the press's cast id and the mine as primary target),
      so the client plays the mine's activate visual group (Creature2 spell4VisualGroupIdActivateSpell 25146,
      a kneeling "use" emote);
    * the arming credits the mine's objective (21313-21315), as before;
    * then the mine casts its own Danger Zone at itself (Easy 85430: 4 s, a 5 m circle; Medium 85629: 3 s,
      7 m; Hard 85630: 2 s, 9 m), the telegraph shown with its ServerSpellStart; a player still inside when
      the cast ends is hit, one who has stepped out is not;
    * the mine stays visible until it has gone off, then despawns.

  Every packet the player is sent is checked by the client's parser (ScriptCase).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.{EncounterSpec, Registry}
  alias BezgelorWorld.Scripts.HycrestInsurrection.Mine
  alias BezgelorWorld.Scripts.TutorialMap

  @quest 10_524
  # {Creature2, Danger Zone, the Dominion lane spawn, objective index of 10524}
  @easy {73_463, 85_430, {72.99, -872.09, 357.63}, 1}
  @medium {73_667, 85_629, {53.51, -872.09, 374.48}, 2}
  @hard {73_668, 85_630, {43.12, -872.09, 395.19}, 3}

  # Build the same lookups as Warmup before arming a mine. Otherwise the first
  # Dismantle can block the zone until after the explosion, before the player moves.
  setup_all do
    BezgelorWorld.StartUp.run()
    BezgelorWorld.Warmup.run()
    :ok
  end

  # The objectives in order: a test of the second or third mine has the ones before it done (`@tag done:`).
  setup ctx do
    id = at_the_mines(Map.get(ctx, :done, 0))

    zone =
      start_zone(
        world_id: 3460,
        instance_id: 720_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, TutorialMap, nil} | mine_bindings()]
      )

    {:ok, id: id, zone: zone}
  end

  # A character with the chain before it done; The Face of the Enemy is at the mines (the Daguns done), `done` of them armed.
  defp at_the_mines(done) do
    id = 62_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    for q <- [10_521, 10_532, 10_533], do: MemoryStore.save_quest(id, %{id: q, state: 3, flags: 0, objectives: [], reset: nil})
    mines = for i <- 1..3, do: if(i <= done, do: 1, else: 0)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 0, objectives: [5 | mines] ++ [0, 0], reset: nil})
    id
  end

  # The bindings the registry makes from the instance data (the mines' `units` entries).
  defp mine_bindings do
    for {_source, spec} <- EncounterSpec.load_instance_encounters(), spec.creature_id in [73_463, 73_667, 73_668],
        do: {:creature, [spec.creature_id], Mine, spec}
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp mine_at(zone, creature_id, at) do
    [c | _] = eventually(fn -> match?([_ | _], l = creatures_of(zone, creature_id, at, 3.0)) && l end, 2_000) || flunk("no mine at #{inspect(at)}")
    c.entity.guid
  end

  # Stand `d` units from `target` (along +x from it), facing it.
  defp stand(zone, guid, {x, y, z} = target, d) do
    me = {x + d, y, z}
    Instance.player_moved(zone, guid, me, {Telegraph.angle_to(me, target), 0.0, 0.0})
    _ = Instance.info(zone)
  end

  defp health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
  end

  defp read_start(payload) do
    r = PacketReader.new(payload)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, _unused, r} = PacketReader.read_uint16(r)
    {:ok, target, _} = PacketReader.read_uint32(r)
    %{cast_id: cast_id, spell4_id: spell4_id, caster: caster, target: target}
  end

  defp starts(packets), do: for({:server_spell_start, p} <- packets, do: read_start(p))

  # Arm the mine standing 1.5 m from it (Dismantle's range is 2 m): the player's own cast is confirmed with
  # the mine as its primary target; the objective credits when the cast ends. Returns the packets.
  defp arm(zone, guid, id, {creature_id, _danger_zone, at, index}) do
    mine = mine_at(zone, creature_id, at)
    stand(zone, guid, at, 1.5)
    _ = collect_packets(200)
    Instance.activate_unit(zone, guid, mine, :cast, 7)

    confirm = await_packet(:server_spell_confirm_cast, 1_000)
    r = PacketReader.new(confirm)
    {:ok, 7, r} = PacketReader.read_uint32(r)
    {:ok, _server_cast_id, r} = PacketReader.read_uint32(r)
    {:ok, target, _} = PacketReader.read_uint32(r)
    assert target == mine, "the confirmed cast names #{target}, not the mine #{mine}"

    # 2 s cast: not yet credited halfway, credited after.
    Process.sleep(1_000)
    assert Enum.at(quest(id).objectives, index) == 0, "credited before the cast ended"
    assert eventually(fn -> Enum.at(quest(id).objectives, index) == 1 end, 2_500), "objective: #{inspect(quest(id))}"
    mine
  end

  defp enter_dominion(zone, id, at),
    do: enter(zone, connection(), id: id, position: at, character: [faction_id: 166, race: 12, class: 4, level: 2], health: 100_000, luck: false)

  test "the data binds the mine script to the three mines, each with its own Danger Zone" do
    for {creature_id, danger_zone, _at, _index} <- [@easy, @medium, @hard] do
      assert [{Mine, spec}] = Registry.lookup(:creature, creature_id)
      assert spec.extra["mine"]["mode"] == "activate"
      assert spec.extra["mine"]["spell"] == danger_zone
    end

    radius = fn spell -> spell |> BezgelorData.Store.get_spell4_telegraphs() |> Enum.map(& &1.param00) |> Enum.max() end
    assert {radius.(85_430), radius.(85_629), radius.(85_630)} == {5.0, 7.0, 9.0}
  end

  @tag done: 2
  test "the Hard mine: armed with the player's animation, it goes off with its telegraph, hits a player still inside, then goes",
       %{id: id, zone: zone} do
    {_c, danger_zone, at, _i} = @hard
    guid = enter_dominion(zone, id, {60.0, -872.09, 395.19})
    mine = arm(zone, guid, id, @hard)

    # The mine casts its Danger Zone at itself, telegraph and all, and is not hidden meanwhile.
    packets = collect_packets(600)
    assert %{caster: ^mine} = Enum.find(starts(packets), &(&1.spell4_id == danger_zone)), "no Danger Zone: #{inspect(starts(packets))}"
    refute Enum.any?(packets, &match?({:server_entity_destroy, _}, &1)), "the mine was hidden before it went off"

    # Still standing inside at the end of its 2 s cast: hit.
    before = health(zone, guid)
    assert eventually(fn -> health(zone, guid) < before end, 3_000), "a player inside was not hit"

    # Then it goes (its despawn 1.5 s after the explosion).
    assert eventually(fn -> creatures_of(zone, 73_668, at, 3.0) == [] end, 3_000), "the mine stayed"
  end

  test "the Easy mine (5 m): a player who steps 6 m away during its cast is not hit", %{id: id, zone: zone} do
    {creature_id, danger_zone, at, _i} = @easy
    guid = enter_dominion(zone, id, {80.0, -872.09, 357.63})
    mine = arm(zone, guid, id, @easy)
    packets = collect_packets(400)
    assert %{caster: ^mine} = Enum.find(starts(packets), &(&1.spell4_id == danger_zone))

    stand(zone, guid, at, 6.0)
    before = health(zone, guid)
    # Its 4 s cast and the explosion.
    Process.sleep(4_500)
    assert health(zone, guid) == before, "hit outside the 5 m circle"
    assert eventually(fn -> creatures_of(zone, creature_id, at, 3.0) == [] end, 3_000), "the mine stayed"
  end

  @tag done: 1
  test "the Medium mine (7 m): a player 6 m away is still inside and hit", %{id: id, zone: zone} do
    {_c, danger_zone, at, _i} = @medium
    guid = enter_dominion(zone, id, {60.0, -872.09, 374.48})
    mine = arm(zone, guid, id, @medium)
    packets = collect_packets(400)
    assert %{caster: ^mine} = Enum.find(starts(packets), &(&1.spell4_id == danger_zone))

    stand(zone, guid, at, 6.0)
    before = health(zone, guid)
    assert eventually(fn -> health(zone, guid) < before end, 4_000), "a player inside the 7 m circle was not hit"
  end

  @tag done: 2
  test "a mine that has gone off does not go off again", %{id: id, zone: zone} do
    {creature_id, danger_zone, at, index} = @hard
    other_id = at_the_mines(2)
    players = for i <- [id, other_id], do: enter_dominion(zone, i, {60.0, -872.09, 395.19})
    mine = mine_at(zone, creature_id, at)
    for guid <- players, do: stand(zone, guid, at, 1.5)

    # Two players arm it, half a second apart: the second is through while it is going off.
    for guid <- players do
      Instance.activate_unit(zone, guid, mine, :cast, 7)
      Process.sleep(500)
    end

    # (A fixed time, not a time of quiet: the people round it send an emote or a stand state every second.)
    packets = collect_packets_for(4_000)
    assert for(i <- [id, other_id], do: Enum.at(quest(i).objectives, index)) == [1, 1], "both have armed it"
    zones = for s <- starts(packets), s.spell4_id == danger_zone, s.caster == mine, uniq: true, do: s.cast_id
    assert [_] = zones
    assert eventually(fn -> creatures_of(zone, creature_id, at, 3.0) == [] end, 3_000)
  end
end
