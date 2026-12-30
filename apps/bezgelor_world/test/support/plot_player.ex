defmodule BezgelorWorld.Test.PlotPlayer do
  @moduledoc """
  A character with a connection of its own, for tests with more than one player at a housing plot: a process that holds the
  connection's state, runs what the test asks of it (`run/2`), and follows the zone when it sends the player through a portal or out
  of an instance, as the real connection does.

  Needs `use BezgelorDb.DataCase` (the processes share the test's database).
  """
  import ExUnit.Assertions

  alias BezgelorDb.DataCase
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.Housing.Commands
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.Instance

  @doc "A new character at `level`, not logged in: `%{character, pid}`."
  def new(level, overrides \\ %{}) do
    {account, character} =
      DataCase.account_with_character(Map.merge(%{level: level, world_id: 625}, overrides))

    %{character: character, pid: start(account.id)}
  end

  @doc "The character logs out (its place is saved), and has a new connection to log in with."
  def log_out(player) do
    account = session(player).account_id
    run(player, fn state -> {:ok, tap(state, &Connection.leave_world/1)} end)
    _ = Manager.call(:list)
    %{player | pid: start(account)}
  end

  defp start(account_id) do
    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account_id}
    }

    spawn_link(fn -> loop(state, []) end)
  end

  defp loop(state, packets) do
    receive do
      {:ask, from, ref, fun} ->
        {answer, state} = fun.(state)
        send(from, {ref, answer})
        loop(state, packets)

      {:packets, from, ref} ->
        send(from, {ref, Enum.reverse(packets)})
        loop(state, [])

      {:"$gen_cast", {:send_packet, opcode, data}} ->
        loop(state, [{opcode, data} | packets])

      # The zone saw the player walk into a portal (`Zone.PortalPads`).
      {:use_portal, unit} ->
        {sent, state} = Instances.portal_interact(state, unit)
        loop(arrive(sent, state), Enum.reverse(sent) ++ packets)

      _ ->
        loop(state, packets)
    end
  end

  @doc "The client loads the map that `sent` told it to load, if it did, and says so."
  def arrive(sent, state) do
    if List.keymember?(sent, :server_world_enter, 0), do: enter_world(state), else: state
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  @doc "Run `fun.(connection state) :: {answer, connection state}` in the player's connection; the answer."
  def run(%{pid: pid}, fun) do
    ref = make_ref()
    send(pid, {:ask, self(), ref, fun})
    assert_receive {^ref, answer}, 20_000
    answer
  end

  @doc "The packets the player was sent since the last call, oldest first."
  def packets(%{pid: pid}) do
    ref = make_ref()
    send(pid, {:packets, self(), ref})
    assert_receive {^ref, packets}, 20_000
    packets
  end

  def session(player), do: run(player, &{&1.session_data, &1})

  @doc "The zone the player is in, `{world id, instance id}`."
  def zone(player), do: session(player).zone_key

  @doc "Where the zone has the player."
  def position(player) do
    session = session(player)
    :sys.get_state(zone_pid(session.zone_key)).entities[session.entity_guid].position
  end

  def zone_pid({world, id}), do: GenServer.whereis(Instance.via_tuple(world, id))

  @doc "Log in and load the map."
  def log_in(player) do
    id = player.character.id

    run(player, fn state ->
      {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
        CharacterSelectHandler.handle(<<id::little-64>>, state)

      {:ok, enter_world(state)}
    end)

    player
  end

  @doc "A `/c house` command (`Housing.Commands`), and the map it leads to."
  def house(player, words) do
    run(player, fn state ->
      {sent, state} = Commands.run(words, state)
      {sent, arrive(sent, state)}
    end)
  end

  @doc "Out of the instance, as by its way out (`Instances.exit_instance/2`)."
  def exit(player, reason \\ :portal) do
    run(player, fn state ->
      {result, sent, state} = Instances.exit_instance(state, reason)
      {result, arrive(sent, state)}
    end)
  end

  @doc "Walk to `position`: the zone and the connection know the player there."
  def go(player, position) do
    run(player, fn state ->
      session = state.session_data
      Instance.player_moved(session.zone_key, session.entity_guid, position, nil)
      {:ok, put_in(state.session_data.entity.position, position)}
    end)

    player
  end
end
