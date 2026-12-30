defmodule BezgelorWorld.Warplots.BattlesClosedTest do
  @moduledoc """
  The queue for warplot battles is closed until an operator opens it, and no battle is made while the client's three
  warplot tables are missing: no plug could be put up, and with no time limit the battle would not end. The warplot
  itself is open all the while. The requests are the client's own; the test process is the leader's connection.
  """
  use BezgelorWorld.Test.WarplotHome

  alias BezgelorData.DataDir
  alias BezgelorData.Warplots, as: Tables
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.{Housing, Instances, Matching, Warplots}
  alias BezgelorWorld.Matching.{Data, Manager, Messages, Result, Rules}
  alias BezgelorWorld.Warplots.Commands

  @warplots 4
  @battleground 0
  @battle_world 1610
  @tables ~w(HousingWarplotPlugInfo.json HousingWarplotBossToken.json Item2WarplotBossToken.json)

  setup do
    Application.put_env(:bezgelor_world, :warplot_queue_members, 1)

    on_exit(fn ->
      for key <- [:warplot_queue_members, :warplot_battles],
          do: Application.delete_env(:bezgelor_world, key)

      :sys.replace_state(Manager, fn s -> %{s | core: Matching.Core.new()} end)
    end)
  end

  defp queue(state, opts \\ []) do
    msg = %{
      match_type: @warplots,
      map_ids: [1],
      matching_game_type_id: 0,
      queue_flags: if(opts[:mercenary], do: Rules.flag(:as_mercenary), else: 0),
      roles: 0,
      prime_level: 0
    }

    :ok = Matching.queue(state, msg, kind: Keyword.get(opts, :kind, :maps), party?: false)
    _ = Manager.sync()

    for e <- Manager.snapshot().entries,
        state.session_data.character_id in Enum.map(e.members, & &1.cid),
        do: e
  end

  # The client's refusal without a reason (text 359337).
  defp assert_refused do
    packet = %module{} = Messages.result(Result.code(:unable_to_queue))
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {opcode, payload} = {module.opcode(), PacketWriter.to_binary(writer)}
    assert_receive {:"$gen_cast", {:send_packet, ^opcode, ^payload}}, 2_000
  end

  # A data folder made before the three tables were extracted.
  defp without_tables do
    dir = Path.join(System.tmp_dir!(), "no_warplot_tables_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    from = DataDir.extracted()
    before = Application.get_env(:bezgelor_data, :extracted_dir)

    for file <- File.ls!(from),
        file not in @tables,
        do: File.ln_s!(Path.join(from, file), Path.join(dir, file))

    Application.put_env(:bezgelor_data, :extracted_dir, dir)
    for table <- [:plugs, :tokens], do: :persistent_term.erase({Tables, table})

    on_exit(fn ->
      if before,
        do: Application.put_env(:bezgelor_data, :extracted_dir, before),
        else: Application.delete_env(:bezgelor_data, :extracted_dir)

      File.rm_rf!(dir)
    end)
  end

  defp battles_running, do: for(%{world_id: @battle_world} = i <- Instances.list(), do: i)
  defp said({packets, _state}), do: packets
  defp line(text), do: Housing.encode(ServerChat.system(text))

  test "closed unless an operator opens it: a warparty and a mercenary are refused",
       %{leader: leader, state: state} do
    guild = warparty(leader)
    assert Warplots.battles() == :closed

    assert queue(state) == []
    assert_refused()
    assert queue(state, mercenary: true) == []
    assert_refused()
    assert queue(state, kind: :random) == []
    assert_refused()
    refute Warplots.busy?(guild.id)

    # Every other queue is as it was.
    assert Warplots.queue_for(@battleground, 0, leader.id, [leader.id]) == {:ok, nil}

    # The warplot is open, and is built on.
    home = at_warplot(state, guild)
    {_, _} = Commands.run(["plug", "2", "336"], home.state)

    wait_until(fn ->
      Enum.find(BezgelorDb.Housing.load(home.residence_id).plots, &(&1.index == 2)).plug_item_id ==
        336
    end)
  end

  test "an operator opens it on a running server, and closes it", %{leader: leader, state: state} do
    warparty(leader)
    assert [closed] = said(Commands.run(["queue"], state))
    assert closed != line("The queue for warplot battles is open.")

    assert said(Commands.run(["queue", "open"], state)) == [
             line("The queue for warplot battles is open.")
           ]

    assert Warplots.battles() == :open
    assert [%{match_type: @warplots}] = queue(state)
    :ok = Matching.leave_queue(state, :all)
    _ = Manager.sync()

    assert said(Commands.run(["queue", "closed"], state)) == [closed]
    assert queue(state) == []
  end

  test "without the client's tables no battle is made, whatever the setting", %{
    leader: leader,
    state: state
  } do
    guild = warparty(leader)
    Application.put_env(:bezgelor_world, :warplot_battles, true)
    assert Data.available?(Data.map(1))

    without_tables()
    assert Warplots.battles() == {:missing, @tables}
    assert queue(state) == []
    assert_refused()

    # Nor by a GM, whose way in is not the queue: by the warplots' own command, which says what is missing, or the group
    # finder's. (With the tables both start one: `BezgelorWorld.E2E.WarplotBattleSessionTest`.)
    refute Data.available?(Data.map(1))
    [told] = said(Commands.run(["battle"], state))

    assert told ==
             line(
               "There are no warplot battles without #{Enum.join(@tables, ", ")}: extract the client's tables again."
             )

    assert Manager.force_match([leader.id], 1) == {:error, :refused}
    assert battles_running() == []

    # Battlegrounds need none of them, and the warplot can be entered.
    assert Enum.any?(Data.maps_for_match_type(@battleground), &Data.available?/1)
    assert {:ok, _} = Warplots.destination(leader.id)
    refute Warplots.busy?(guild.id)
  end
end
