defmodule BezgelorWorld.E2E.RoseForgottenHandInSessionTest do
  @moduledoc """
  "A Rose Forgotten" (Quest2 9614 Exile, 9615 Dominion; The Defile) handed in over the wire, from the datachron and far
  from Doctor Rose: the quest is complete, and its money and reputation are paid once, however often the client asks and
  also after a new login.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Inventory, Reputations}
  alias BezgelorProtocol.ClientMessages
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{GroupRun, TestClient}
  alias BezgelorWorld.Quest.{DbStore, Info, Relations}
  alias BezgelorWorld.Zone.InstanceSupervisor

  @moduletag timeout: 600_000

  @world 1061
  @defile 2228
  @pod {4715.587, -935.293, -4892.326}
  @achieved 2
  @completed 3

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_rose_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_rose_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_rose_listener)}
  end

  setup do
    # The stores the live server uses: the reward is read from the database.
    saved =
      for key <- [:quest_store, :progress_store],
          do: {key, Application.fetch_env!(:bezgelor_world, key)}

    on_exit(fn ->
      for {key, store} <- saved, do: Application.put_env(:bezgelor_world, key, store)
    end)

    Application.put_env(:bezgelor_world, :quest_store, DbStore)
    Application.put_env(:bezgelor_world, :progress_store, BezgelorWorld.Progress.DbStore)

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)

    # The world loads its spawns before it serves the first entry (longer than the entry's wait, cold).
    pid =
      case InstanceSupervisor.start_instance(@world, 1, %{id: @world, name: "The Defile"}) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    :sys.get_state(pid, 240_000)
    :ok
  end

  # {side, faction, quest, the reputation its row pays}
  for {side, faction, quest, reputation} <- [
        {"Exile", 167, 9614, 1341},
        {"Dominion", 166, 9615, 1342}
      ] do
    test "#{side}: handed in from the datachron, paid once", ctx do
      quest = unquote(quest)
      reputation = unquote(reputation)
      p = GroupRun.player("Rose", 1, 1, 50, unquote(faction), at: {@world, @defile, @pod})
      id = p.character.id

      {:ok, info} = Info.get(quest)
      # The client shows its hand-in button only for a quest some creature receives.
      assert Info.communicator_received?(info)
      assert Relations.receivers(quest) != []

      :ok =
        DbStore.save_quest(id, %{
          id: quest,
          state: @achieved,
          flags: 2,
          objectives: Enum.map(info.objectives, &Info.max_progress/1),
          reset: nil
        })

      client = GroupRun.enter(ctx.port, p)
      before = purse(id, reputation)
      hand_in = ClientMessages.quest_complete(quest, 0, true)

      client = TestClient.send_packet(client, :client_quest_complete, hand_in)
      {client, state} = TestClient.expect(client, :server_quest_state_change)
      assert Wire.quest_state(state) == {quest, @completed}

      money = Info.reward_money(info)
      [{^reputation, points}] = Info.reward_reputations(info)
      assert money > 0 and points > 0
      paid = {elem(before, 0) + money, elem(before, 1) + points}

      Enum.find_value(1..100, fn _ ->
        purse(id, reputation) == paid || (Process.sleep(100) && nil)
      end)

      assert purse(id, reputation) == paid

      # Asked twice more, and once more after a new login.
      client =
        Enum.reduce(1..2, client, fn _, c ->
          TestClient.send_packet(c, :client_quest_complete, hand_in)
        end)

      {client, _} = TestClient.collect(client, 2_000)
      assert purse(id, reputation) == paid
      TestClient.close(client)

      client = GroupRun.enter(ctx.port, p)
      client = TestClient.send_packet(client, :client_quest_complete, hand_in)
      {client, _} = TestClient.collect(client, 2_000)
      assert purse(id, reputation) == paid
      assert %{state: @completed} = Enum.find(DbStore.load(id), &(&1.id == quest))
      TestClient.close(client)
    end
  end

  defp purse(id, reputation),
    do: {Inventory.get_currency(id, :gold), Map.get(Reputations.amounts(id), reputation, 0)}
end
