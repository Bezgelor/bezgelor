defmodule BezgelorWorld.BugReport.SharedProcessesNameThePlayerTest do
  @moduledoc """
  The friends list, the chat channels and a trade work for more than one player. Their log lines name the player
  whose request it was, and the next line doesn't inherit it.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.SocialCase
  import ExUnit.CaptureLog

  alias BezgelorWorld.BugReport.LogBuffer
  alias BezgelorWorld.Social.{Chat, Friends}
  alias BezgelorWorld.Trade.Server

  @moduletag :database

  @guid_a 0x2000_00A1
  @guid_b 0x2000_00B2

  # The tests log warnings only; what is asked for here are info lines.
  setup do
    modules = [Friends, Chat, Server]
    Enum.each(modules, &Logger.put_module_level(&1, :info))
    on_exit(fn -> Enum.each(modules, &Logger.delete_module_level/1) end)

    start_db()
    {:ok, a: create_character("Lima"), b: create_character("Mike")}
  end

  defp lines(character, text) do
    character.id
    |> LogBuffer.lines(limit: 4_000)
    |> Enum.map(& &1.text)
    |> Enum.filter(&String.contains?(&1, text))
  end

  defp player_of(process) do
    pid = if is_pid(process), do: process, else: Process.whereis(process)
    {:dictionary, dictionary} = Process.info(pid, :dictionary)
    metadata = Map.new(dictionary[:"$logger_metadata$"] || %{})
    {metadata[:character_id], metadata[:character]}
  end

  test "the friends list and the chat keep nobody's name after a login, a request and a logout",
       %{a: a, b: b} do
    pid = login(a, :a)
    login(b, :b)
    assert {nil, nil} = player_of(Friends)
    assert {nil, nil} = player_of(Chat)

    # Type 3 is a rival: listed at once, without an invite.
    # A report's buffer keeps no line of the chat, so the log itself is read for the channel.
    log =
      capture_log([format: "$metadata$message\n", metadata: [:character_id]], fn ->
        Friends.add_by_identity(a.id, {1, b.id}, 3, "")
        Chat.join(b.id, 18, "Loglines", "", 1)
        settle()
      end)

    assert [_] = lines(a, "#{a.name} listed #{b.name}")
    assert [] = lines(b, "#{a.name} listed #{b.name}")
    assert log =~ "character_id=#{b.id} [Chat] #{b.name} joined channel Loglines"
    assert {nil, nil} = player_of(Friends)
    assert {nil, nil} = player_of(Chat)

    logout(a, pid)
    assert {nil, nil} = player_of(Friends)
    assert {nil, nil} = player_of(Chat)
  end

  test "a trade's line names the player who asked, not the one who began it", %{a: a, b: b} do
    test = self()
    {:ok, a_conn} = Agent.start(fn -> nil end)
    {:ok, b_conn} = Agent.start(fn -> nil end)
    on_exit(fn -> Enum.each([a_conn, b_conn], &Process.exit(&1, :kill)) end)

    stands = %{@guid_a => stand(a, a_conn, 0.0), @guid_b => stand(b, b_conn, 3.0)}

    {:ok, trade} =
      Server.start_link(%{
        trade_id: System.unique_integer([:positive]),
        initiator: %{character_id: a.id, guid: @guid_a, name: a.name, connection: a_conn},
        target_guid: @guid_b,
        world: {1, 1},
        probe: &Map.take(stands, &1),
        deliver: fn pid, packet -> send(test, {:to, pid, packet}) end
      })

    assert %{phase: :invited} = GenServer.call(trade, :snapshot)
    assert [_] = lines(a, "#{a.name} invites #{b.name}")
    assert {nil, nil} = player_of(trade)

    Server.request(b.id, :accept_invite)
    # More than anybody has: the server cuts it down and says so.
    Server.request(b.id, {:set_money, 4_000_000_000})
    assert %{phase: :open} = GenServer.call(trade, :snapshot)

    assert [_] = lines(b, "#{b.name} asked for 4000000000 credits")
    assert [] = lines(a, "#{b.name} asked for")
    assert {nil, nil} = player_of(trade)
    Server.request(a.id, :cancel)
  end

  defp stand(character, connection, x) do
    %{
      character_id: character.id,
      name: character.name,
      faction: character.faction_id,
      level: 3,
      position: {x, 0.0, 0.0},
      alive?: true,
      in_combat?: false,
      connection: connection
    }
  end
end
