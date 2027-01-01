defmodule BezgelorBots.CommandsTest do
  @moduledoc """
  `/c bots`, typed by staff: each command through the world's chat handler (its permission, its audit entry) to the
  bots. The bodies are stand-ins; what a body does when it is logged out is in `BezgelorBots.BotLinkTest`.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorBots.Commands
  alias BezgelorDb.Authorization
  alias BezgelorProtocol.{Opcode, ServerMessages}
  alias BezgelorWorld.Handler.ClientChatHandler

  defmodule StandIn do
    @moduledoc false
    use GenServer

    def init(state), do: {:ok, state}

    def handle_call(:info, _from, state),
      do: {:reply, %{attached: true, traces: ["hunts a Yeti", "rests"]}, state}

    def handle_call({:log_out, reason}, _from, %{test: test, id: id} = state) do
      send(test, {:logged_out, id, reason})
      {:stop, :normal, :ok, state}
    end

    # The manager sets how awake it is.
    def handle_cast(_message, state), do: {:noreply, state}
  end

  setup do
    saved = Application.get_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, false)

    on_exit(fn ->
      if is_nil(saved),
        do: Application.delete_env(:bezgelor_world, :gm_commands_for_all),
        else: Application.put_env(:bezgelor_world, :gm_commands_for_all, saved)
    end)

    ExUnit.CaptureIO.capture_io(fn -> Authorization.Sync.run() end)
    :ok
  end

  defp staff(role) do
    account = create_account("botstaff")
    {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name(role))

    %{
      session_data: %{
        account_id: account.id,
        character_id: 4242,
        character_name: "Staff",
        world_id: 426
      }
    }
  end

  # The lines a staff member reads.
  defp type(line, state) do
    {packets, _state} = ClientChatHandler.command(line, state)

    for {:server_chat, payload} <- packets,
        do: ServerMessages.decode(Opcode.to_integer(:server_chat), payload).text
  end

  defp bot_online(id, name, more \\ %{}) do
    {:ok, pid} =
      GenServer.start(StandIn, %{test: self(), id: id},
        name: {:via, Registry, {BezgelorBots.Bodies, id}}
      )

    on_exit(fn -> Process.exit(pid, :kill) end)

    bot = %{
      pid: pid,
      name: name,
      owner: 9,
      token: 1,
      tier: "hot",
      near: true,
      world: 426,
      level: 7,
      doing: "fighting",
      note: nil,
      memory: 0,
      online_s: 120
    }

    # In the manager's own process, which so hears when the bot is gone, as of a real one.
    :sys.replace_state(BezgelorBots.Manager, fn state ->
      Process.monitor(pid)
      put_in(state.online[id], Map.merge(bot, more))
    end)
  end

  defp logged_out(id, reason, tries \\ 100) do
    assert_receive {:logged_out, ^id, ^reason}, 5_000
    left = Enum.map(BezgelorBots.status().online, & &1.character_id)

    cond do
      id not in left ->
        refute_received {:logged_out, _, :kicked}

      tries == 0 ->
        flunk("bot #{id} is still there")

      true ->
        send(self(), {:logged_out, id, reason}) && Process.sleep(20) &&
          logged_out(id, reason, tries - 1)
    end
  end

  test "on a server without bots each says so" do
    for line <- ["status", "why Brenis", "kick all", "off", "on"],
        do: assert(Commands.run(String.split(line), %{}) == ["This server runs without bots."])
  end

  describe "on a server with bots" do
    setup do
      for child <- BezgelorBots.Application.core(), do: start_supervised!(child)
      bot_online(71, "Brenis Ashford")
      bot_online(72, "Brenda Stone", %{world: 990})
      bot_online(73, "Tarn Vale")
      {:ok, admin: staff("Admin")}
    end

    test "status: how many, where, and the switch", %{admin: admin} do
      assert [line, "Where: " <> where] = type("bots status", admin)
      assert line =~ "Bots are on. In the world: 3 of 600; near people 3,"
      assert where =~ ~r/ 2, .* 1$/
    end

    test "why: what it does and what its program says", %{admin: admin} do
      assert [line, "  hunts a Yeti", "  rests"] = type("bots why brenis ashford [bot]", admin)
      assert line =~ "Brenis Ashford: level 7, fighting, in "
      assert line =~ "account 9, its program is connected."
      # The start of a name is enough when one bot has it.
      assert ["Tarn Vale: " <> _ | _] = type("bots why tarn", admin)
      assert type("bots why bren", admin) == ["Which one? Brenda Stone, Brenis Ashford"]
      assert type("bots why Nobody", admin) == ["No bot in the world has the name Nobody."]
    end

    test "kick: one, those of the world, all", %{admin: admin} do
      assert ["Logging out: Tarn Vale." <> _] = type("bots kick Tarn Vale", admin)
      logged_out(73, :kicked)

      assert ["Logging out: Brenis Ashford." <> _] = type("bots kick here", admin)
      logged_out(71, :kicked)

      assert ["Logging out: Brenda Stone." <> _] = type("bots kick all", admin)
      logged_out(72, :kicked)
      assert type("bots kick all", admin) == ["No bot is there."]
    end

    test "off and on, and both are in the audit log", %{admin: admin} do
      assert ["Every bot is logging out." <> _] = type("bots off", admin)
      for id <- 71..73, do: assert_receive({:logged_out, ^id, :bots_off}, 5_000)
      assert ["Bots are off: none may enter." <> _ | _] = type("bots status", admin)
      assert type("bots on", admin) == ["Bots may enter again."]
      assert BezgelorBots.status().on

      log = Authorization.list_audit_log(admin_id: admin.session_data.account_id)
      assert Enum.all?(log, &(&1.action == "gm_command.bots"))

      assert Enum.sort(for entry <- log, do: entry.details["command"]) == [
               "bots off",
               "bots on",
               "bots status"
             ]
    end

    test "a Game Master may not", %{} do
      for line <- ["bots off", "bots kick all", "bots status"] do
        assert [refusal] = type(line, staff("Game Master"))
        assert refusal =~ "bots.manage"
      end

      assert BezgelorBots.status().on
      refute_received {:logged_out, _, _}
    end

    test "anything else gets the usage", %{admin: admin} do
      for line <- ["bots", "bots dance", "bots kick"],
          do: assert(["Usage: /c bots status" <> _] = type(line, admin))
    end
  end
end
