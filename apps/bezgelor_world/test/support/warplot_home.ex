defmodule BezgelorWorld.Test.WarplotHome do
  @moduledoc """
  A warparty and its warplot, in the real zone instance: what the warplot tests share. `use` it for the database, a
  level 50 `leader` with their own connection `state` in the open world, and plugs that are built in 40 ms.
  """
  import BezgelorWorld.TestHelpers

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.Guild.Manager, as: Guilds
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Test.PlugHome
  alias BezgelorWorld.Warplots
  alias BezgelorWorld.Warplots.Commands
  alias BezgelorWorld.Zone.Instance

  defmacro __using__(_opts) do
    quote do
      use BezgelorDb.DataCase

      import BezgelorWorld.Test.WarplotHome
      import BezgelorWorld.TestHelpers

      setup do
        :ok = BezgelorWorld.Guild.Manager.reload()
        BezgelorWorld.Test.PlugHome.build_fast()
        {account, leader} = account_with_character(%{level: 50, world_id: 625})
        {:ok, leader: leader, state: BezgelorWorld.Test.WarplotHome.log_in(account, leader)}
      end
    end
  end

  @doc "`character`'s connection, in the open world."
  def log_in(account, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, PlugHome.connection(account))

    enter_world(state)
  end

  @doc "The client has loaded the world it was sent to."
  def enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  @doc "A warparty of `leader`'s: the guild mirror's view."
  def warparty(leader, name \\ "Iron Test") do
    Guilds.register(leader.id, %{
      type: 3,
      name: name,
      master_title: "Warlord",
      council_title: "Officer",
      member_title: "Soldier",
      standard: nil,
      alternate_cost: false,
      fee: 0
    })

    Guilds.sync()
    Warplots.warparty(leader.id)
  end

  @doc "`character` in the warparty, with rank 9 (which may do `permissions`, a mask)."
  def add_member(guild, character, permissions \\ 0x800) do
    {:ok, _} =
      BezgelorDb.Guilds.apply_ops([
        {:rank, guild.id, 9, %{permissions: permissions}},
        {:member, guild.id, character.id, %{rank: 9}}
      ])

    :ok = Guilds.reload()
  end

  @doc "The leader in the warplot: `%{state, key, pid, player, residence_id, guild}`."
  def at_warplot(state, guild) do
    {_packets, state} = Commands.run([], state)
    state = enter_world(state)
    {world, id} = key = state.session_data.zone_key
    pid = GenServer.whereis(Instance.via_tuple(world, id))

    %{
      state: state,
      key: key,
      pid: pid,
      player: state.session_data.entity_guid,
      residence_id: BezgelorDb.Warplots.get_by_guild(guild.id).id,
      guild: guild
    }
  end

  @doc """
  `character` stands in zone `key` too, on a connection that hands the test what it is sent: `{character id, opcode,
  payload}`, and `{character id, :run}` for a request to run there (a teleport out).
  """
  def join(key, character) do
    character = BezgelorDb.Characters.get_character(character.id)
    guid = EntityId.player(character.id)
    test = self()

    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, payload}} ->
              send(test, {character.id, opcode, payload})

            {:run, _from, _ref, _fun} ->
              send(test, {character.id, :run})

            _ ->
              :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: character.level,
      position: {252.0, -910.3, 335.3},
      rotation: {0.0, 0.0, 0.0}
    }

    :ok = Instance.enter(key, entity, character, conn)
    {world, id} = key

    wait_until(fn ->
      Map.has_key?(
        :sys.get_state(GenServer.whereis(Instance.via_tuple(world, id))).player_info,
        guid
      )
    end)

    guid
  end
end
