defmodule BezgelorWorld.Quest.WatchersWarningTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, only: [ahead: 3, spawn_creature: 3]

  import BezgelorWorld.ScriptCase,
    only: [start_zone: 0, connection: 0, enter: 3, await_packet: 2, activity: 2]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Handler.QuestHandler
  alias BezgelorWorld.Quest.{Abilities, KillCredit, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{Instance, PlayerQuests}

  @quest 6629
  @awaken 10_304
  @horn 34_573
  @challenge 480
  @jabbit 31_562
  @dawngrazer 31_561

  test "accept and world entry offer the horn until the fifth animal wakes" do
    info = %{
      character: %{id: nil, level: 7, race: 1, class: 3, faction_id: 167},
      quests:
        QuestLog.new([
          %{id: 6628, state: QuestLog.state(:completed)}
        ])
    }

    # Taken at its giver.
    givers = BezgelorWorld.Quest.Relations.givers(@quest)
    assert givers != []

    {info, out} =
      PlayerQuests.accept(info, @quest, PlayerQuests.no_item(), %{visible_creatures: givers})

    assert QuestLog.quest_state(info.quests, @quest) == QuestLog.state(:accepted)
    assert [{:server_quest_spell_shortcut, data}] = Abilities.entry_packets(info.quests)
    assert {:player, :server_quest_spell_shortcut, data} in out
    assert_shortcut(data, 1)

    {info, out} = PlayerQuests.objective_advanced(info, @quest, 0, 5)

    assert {:player, :server_quest_spell_shortcut, removal} =
             List.keyfind(out, :server_quest_spell_shortcut, 1)

    assert_shortcut(removal, 0)
    refute PlayerQuests.quest_ability?(info, @horn)
  end

  test "killing or talking to animals does not awaken them, and Dazeroot kills still count" do
    info = %{
      character: %{id: nil, level: 7, race: 1, class: 3, faction_id: 167},
      quests: QuestLog.new([%{id: @quest, state: 1}])
    }

    {info, _} = PlayerQuests.creature_killed(info, @jabbit)
    {info, _} = PlayerQuests.interacted(info, @dawngrazer)
    {info, _} = PlayerQuests.creature_killed(info, 30_322)
    # A Dazeroot adds its XpMultiplier's share of the per-mille step of 7 (KillCredit).
    dazeroot = KillCredit.permille(%{count: 7}, 30_322)
    assert is_integer(dazeroot)
    assert info.quests.quests[@quest].objectives == [0, dazeroot]
  end

  test "coming up to a hypnotized animal does not awaken it" do
    for animal <- [@dawngrazer, @jabbit],
        do: refute(ObjectiveRules.approach_unit?(animal), "#{animal}")
  end

  test "the full horn channel counts each nearby animal once and leaves distant animals alone" do
    {world, _} = zone = start_zone()
    jabbit = spawn_creature(world, {4.0, 0.0, 0.0}, creature_id: @jabbit, faction: 219)
    grazer = spawn_creature(world, {0.0, 0.0, 11.0}, creature_id: @dawngrazer, faction: 219)
    spawn_creature(world, {0.0, 0.0, 13.0}, creature_id: @jabbit, faction: 219)

    assert cast_horn(zone) == {[2, 0], 0}
    assert_receive {:connection_message, {:hide_creature, ^jabbit}}
    assert_receive {:connection_message, {:hide_creature, ^grazer}}
  end

  test "the challenge counts each Dazeroot in the horn's telegraph once per channel" do
    {world, _} = zone = start_zone()
    spawn_creature(world, ahead({0.0, 0.0, 0.0}, 0.0, 8.0), creature_id: 30_322, faction: 1400)
    spawn_creature(world, ahead({0.0, 0.0, 0.0}, 0.0, 10.0), creature_id: 31_738, faction: 1400)
    # Behind the player, within range but outside the horn's telegraph.
    spawn_creature(world, {0.0, 0.0, 8.0}, creature_id: 31_738, faction: 1400)

    assert cast_horn(zone) == {[0, 0], 2}
  end

  defp cast_horn({world, instance} = zone) do
    {_account, %{id: id}} = account_with_character(%{level: 7, class: 3})
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

    conn = connection()
    guid = enter(zone, conn, id: id, character: [level: 7, class: 3])
    state = %{session_data: %{world_id: world, instance_id: instance, entity_guid: guid}}

    assert :ok = activity(zone, {:challenge, guid, :activate, @challenge, 1})

    payload = Wire.cast_objective_ability(7, @horn, 0)
    assert {:ok, ^state} = QuestHandler.CastObjectiveAbility.handle(payload, state)

    assert %{client_cast_id: 7, server_unique_id: cast_id} =
             Decode.confirm(await_packet(:server_spell_confirm_cast, 10_000))

    assert_receive {:sent, :server_spell_finish, <<^cast_id::little-32>>, :ok}, 10_000
    challenges = activity(zone, {:player_challenges, guid}).challenges
    Instance.leave(zone, guid)
    BezgelorWorld.SocialCase.logout(%{id: id}, conn)
    assert %{count: count} = challenges.active[@challenge]
    {MemoryStore.dump(id).quests[@quest].objectives, count}
  end

  defp assert_shortcut(data, add) do
    {:ok, @horn, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, 2, reader} = PacketReader.read_bits(reader, 3)
    {:ok, @awaken, reader} = PacketReader.read_uint32(reader)
    assert {:ok, ^add, _} = PacketReader.read_bits(reader, 1)
  end
end
