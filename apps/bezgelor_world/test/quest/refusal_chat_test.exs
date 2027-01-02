defmodule BezgelorWorld.Quest.RefusalChatTest do
  @moduledoc """
  A refused quest accept or turn-in tells the player why, in one System chat line, and writes one
  `[Quest] refused` warning line (the day-one bot reports warnings with their logs). The chat line is
  limited to once per quest in a few seconds.

  Real client data:

    * "Fiery Distraction" (3886, the warrior Exile refusal of the levelling bot, q3886 turn_in_refused):
      the SucceedCSI objective 5053 (index 0, the torch 13630) is a sequential prerequisite of the checklist
      5052 (index 1, three lights of TargetGroup 1460, the torch 13623). A light before the CSI step does
      not count, so a bot that lights the torches first and does not light them again is never Achieved;
    * "A Banner Day" (8962, the spellslinger Exile refusal, q8962 accept_refused): a task (type 11) with no
      prerequisite quest and no objective. A fresh spellslinger takes it with the giver out of view.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @warrior 1
  @spellslinger 7
  @ctx %{visible_creatures: [11066], unit: %{}}

  setup do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, MemoryStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    {:ok, id: 900_000_000 + System.unique_integer([:positive])}
  end

  defp info(id, class \\ @warrior, level \\ 4) do
    %{
      character: %{id: id, level: level, race: 1, class: class, faction_id: 167},
      quests: QuestLog.new(MemoryStore.load(id))
    }
  end

  # The packet the player is sent for `text`: the same bytes ServerChat.system/1 writes.
  defp chat(text) do
    {:ok, writer} = ServerChat.write(ServerChat.system(text), PacketWriter.new())
    {:player, :server_chat, PacketWriter.to_binary(writer)}
  end

  defp chat_lines(out), do: Enum.filter(out, &match?({:player, :server_chat, _}, &1))

  defp accept(info, quest_id, ctx \\ @ctx),
    do: PlayerQuests.accept(info, quest_id, PlayerQuests.no_item(), ctx)

  defp complete(info, quest_id, opts \\ []) do
    PlayerQuests.complete(
      info,
      quest_id,
      Keyword.get(opts, :reward, 0),
      Keyword.get(opts, :communicator, false),
      Keyword.get(opts, :ctx, @ctx)
    )
  end

  defp seed(id, quest_id, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest_id,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  describe "a refused accept" do
    test "no giver near: one chat line and one log line", %{id: id} do
      log =
        capture_log(fn ->
          {_info, out} = accept(info(id), 3886, %{visible_creatures: [], unit: %{}})

          assert chat_lines(out) == [
                   chat("The quest giver is not nearby. Move closer to them and try again.")
                 ]
        end)

      assert log =~ "[Quest] refused op=accept quest=3886 reason=no_quest_giver character=#{id}"
    end

    test "a quest already in progress", %{id: id} do
      {info, _} = accept(info(id), 3886)
      {_info, out} = accept(info, 3886)

      assert chat_lines(out) == [chat("You already have this quest.")]
    end

    # GitHub #3152: a client that had lost "Primal Extraction" (6995) kept it as a missed call. The server held it,
    # refused each accept, and told the client nothing about the quest.
    test "a quest already in progress: the client is told where it stands, the state before the progress",
         %{id: id} do
      seed(id, 3886, 1, [0, 2])
      {_info, out} = accept(info(id), 3886)

      assert [
               {:player, :server_quest_state_change, state},
               {:player, :server_quest_objective_update, step},
               line
             ] =
               out

      # quest id (15 bits) and state (uint32); quest id, objective index and progress (uint32 each)
      assert {:ok, 3886, r} = PacketReader.read_bits(PacketReader.new(state), 15)
      assert {:ok, 1, _} = PacketReader.read_uint32(r)
      assert {:ok, 3886, r} = PacketReader.read_bits(PacketReader.new(step), 15)
      assert {:ok, 1, _} = PacketReader.read_uint32(r)
      assert line == chat("You already have this quest.")
    end

    test "again within seconds: no second chat line, but the client is told where the quest stands",
         %{id: id} do
      seed(id, 3886, 1, [0, 0])
      {info, _} = accept(info(id), 3886)
      {_info, out} = accept(info, 3886)

      assert [{:player, :server_quest_state_change, _}] = out
    end

    test "a quest already finished", %{id: id} do
      seed(id, 3886, 3, [0, 0])
      {_info, out} = accept(info(id), 3886)

      assert out == [chat("You have already finished this quest.")]
    end

    @tag :no_client_data
    test "a quest the game does not know", %{id: id} do
      {_info, out} = accept(info(id), 999_999_999)

      assert out == [chat("The game has no quest with that number.")]
    end

    test "a prerequisite not met: the level, in the words of /c why", %{id: id} do
      # A level 10 quest (3130, 3148 to 3151 are the same); the player is level 4 and the giver is in view.
      {quest_id, giver} =
        Enum.find_value([3130, 3148, 3149, 3150, 3151], fn quest_id ->
          case Relations.givers(quest_id) do
            [giver | _] -> {quest_id, giver}
            [] -> nil
          end
        end)

      {_info, out} = accept(info(id), quest_id, %{visible_creatures: [giver], unit: %{}})

      assert out == [chat("You cannot take this quest yet: needs level 10 (you are level 4).")]
    end

    test "an accept that works sends no refusal", %{id: id} do
      {info, out} = accept(info(id), 3886)

      assert chat_lines(out) == []
      assert QuestLog.quest_state(info.quests, 3886) == QuestLog.state(:accepted)
    end
  end

  describe "a refused turn-in" do
    test "a quest not in the log", %{id: id} do
      {_info, out} = complete(info(id), 3886)

      assert out == [chat("You do not have this quest in progress.")]
    end

    test "a turn-in with the reward the quest does not offer", %{id: id} do
      seed(id, 3886, 2, [1, 3])
      {_info, out} = complete(info(id), 3886, reward: 999_999)

      assert out == [chat("That reward is not one this quest offers.")]
    end

    test "a turn-in by communicator the quest does not allow", %{id: id} do
      seed(id, 3886, 2, [1, 3])
      {_info, out} = complete(info(id), 3886, communicator: true)

      assert out == [
               chat("This quest cannot be handed in by communicator. Hand it in to its receiver.")
             ]
    end

    test "the receiver is not nearby: names it", %{id: id} do
      seed(id, 3886, 2, [1, 3])
      {_info, out} = complete(info(id), 3886, ctx: %{visible_creatures: [], unit: %{}})

      [{:player, :server_chat, _} = line] = chat_lines(out)
      assert line == chat(receiver_line())
    end

    test "not finished: names the objective still to do, as /c why does", %{id: id} do
      seed(id, 3886, 1, [1, 0])

      log =
        capture_log(fn ->
          {_info, out} = complete(info(id), 3886)
          assert [{:player, :server_chat, _}] = chat_lines(out)
        end)

      assert log =~ "[Quest] refused op=turn_in quest=3886 reason=not_achieved character=#{id}"
    end
  end

  describe "the bot's refusal of 3886: the torches before the CSI step" do
    test "lit before the CSI step, they do not count; the turn-in is refused and names the checklist",
         %{id: id} do
      i = info(id)
      {i, _} = accept(i, 3886)
      {i, _} = PlayerQuests.activated(i, 13623, 1001, 0)
      {i, _} = PlayerQuests.activated(i, 13623, 1002, 1)
      {i, _} = PlayerQuests.activated(i, 13623, 1003, 2)
      {i, _} = PlayerQuests.activated(i, 13630, 1004, 3)

      assert i.quests.quests[3886].objectives == [1, 0]

      log =
        capture_log(fn ->
          {_i, out} = complete(i, 3886)
          assert [{:player, :server_chat, _}] = chat_lines(out)
        end)

      assert log =~ "[Quest] refused op=turn_in quest=3886 reason=not_achieved"
    end

    test "lit again after the CSI step, the checklist counts and the turn-in goes through", %{
      id: id
    } do
      i = info(id)
      {i, _} = accept(i, 3886)
      {i, _} = PlayerQuests.activated(i, 13623, 1001, 0)
      {i, _} = PlayerQuests.activated(i, 13630, 1004, 3)
      {i, _} = PlayerQuests.activated(i, 13623, 1005, 0)
      {i, _} = PlayerQuests.activated(i, 13623, 1006, 1)
      {i, _} = PlayerQuests.activated(i, 13623, 1007, 2)

      assert i.quests.quests[3886].objectives == [1, 3]
      assert i.quests.quests[3886].state == QuestLog.state(:achieved)
    end
  end

  describe "the bot's refusal of 8962" do
    test "a spellslinger takes A Banner Day with no giver near, so the refusal is not a rule of the quest",
         %{id: id} do
      {info, out} = accept(info(id, @spellslinger), 8962, %{visible_creatures: [], unit: %{}})

      assert chat_lines(out) == []

      assert QuestLog.quest_state(info.quests, 8962) in [
               QuestLog.state(:accepted),
               QuestLog.state(:achieved)
             ]
    end
  end

  describe "rate limit" do
    @describetag :no_client_data

    test "a second refusal of the same quest within the window is not said again, but is still logged",
         %{id: id} do
      log =
        capture_log(fn ->
          {info, out1} = accept(info(id), 3886, %{visible_creatures: [], unit: %{}})
          {_info, out2} = accept(info, 3886, %{visible_creatures: [], unit: %{}})

          assert length(chat_lines(out1)) == 1
          assert chat_lines(out2) == []
        end)

      assert length(String.split(log, "[Quest] refused op=accept quest=3886")) == 3
    end

    test "another quest is said at once", %{id: id} do
      {info, out1} = accept(info(id), 3886, %{visible_creatures: [], unit: %{}})
      {_info, out2} = accept(info, 3148, %{visible_creatures: [], unit: %{}})

      assert length(chat_lines(out1)) == 1
      assert length(chat_lines(out2)) == 1
    end

    test "after the window the quest is said again", %{id: id} do
      {info, _} = accept(info(id), 3886, %{visible_creatures: [], unit: %{}})
      long_ago = System.monotonic_time(:millisecond) - 10_000
      info = Map.put(info, :quest_refusals_at, %{3886 => long_ago})
      {_info, out} = accept(info, 3886, %{visible_creatures: [], unit: %{}})

      assert length(chat_lines(out)) == 1
    end
  end

  defp receiver_line do
    name =
      case BezgelorData.get_creature_with_name(11066) do
        {:ok, %{name: name}} when name != "" -> name
        _ -> nil
      end

    "The receiver of this quest is not nearby. Go to #{name} to hand it in."
  end
end
