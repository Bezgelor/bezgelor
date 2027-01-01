defmodule BezgelorWorld.Test.PlugHome do
  @moduledoc """
  A player at home with a finished plug, in the real residence zone instance: what the flow tests of a plug's units
  share. `use BezgelorWorld.Test.PlugHome` sets up `owner` and `state` for each test and takes the zones away after it.
  """
  import ExUnit.Assertions
  import BezgelorWorld.TestHelpers

  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Housing.{Commands, Plugs}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625

  defmacro __using__(_opts) do
    quote do
      use BezgelorDb.DataCase

      import BezgelorWorld.Test.PlugHome
      import BezgelorWorld.TestHelpers

      setup do
        {account, owner} = account_with_character(%{level: 50, world_id: 625})
        BezgelorWorld.Test.PlugHome.build_fast()
        {:ok, owner: owner, state: BezgelorWorld.Test.PlugHome.connection(account)}
      end
    end
  end

  @doc "Plugs are built in 40 ms for this test; the zones it leaves are stopped after it."
  def build_fast do
    old = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 40)

    ExUnit.Callbacks.on_exit(fn ->
      if old,
        do: Application.put_env(:bezgelor_world, :housing_build_ms, old),
        else: Application.delete_env(:bezgelor_world, :housing_build_ms)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)
  end

  @doc "A connection of `account` that has not chosen its character yet."
  def connection(account),
    do: %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

  @doc "The owner at home, with no plug yet."
  def at_home(state, owner) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, state)

    {_packets, state} = state |> enter_world() |> then(&Commands.run(["home"], &1))
    state = enter_world(state)
    {world, id} = key = state.session_data.zone_key

    %{
      state: state,
      key: key,
      pid: GenServer.whereis(Instance.via_tuple(world, id)),
      player: state.session_data.entity_guid,
      residence_id: id
    }
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  @doc "The home once plug `plug` is finished on plot `plot`, with the `count` units it stands."
  def build(home, plug, count, plot) do
    {_, state} = Commands.run(["plug", "#{plot}", "#{plug}", "2"], home.state)

    try do
      wait_until(fn -> length(nodes(home.key, plot)) == count end, 5_000)
    rescue
      ExUnit.AssertionError ->
        flunk("plug #{plug} stands #{length(nodes(home.key, plot))} units, not #{count}")
    end

    Map.merge(home, %{state: state, plot: plot, nodes: nodes(home.key, plot)})
  end

  def unplug(home), do: Commands.run(["unplug", "#{home.plot}"], home.state)

  def nodes({world, id}, plot),
    do:
      Instance.via_tuple(world, id) |> GenServer.call({:housing, {:plug_nodes, plot}}) |> elem(1)

  @doc "One of the plug's own units, by its Creature2."
  def node(home, creature_id), do: Enum.find(home.nodes, &(&1.creature_id == creature_id))

  @doc "The living units of Creature2 `creature_id` within `reach` m of the plug's first unit."
  def units(home, creature_id, reach \\ 60.0) do
    [%{position: at} | _] = home.nodes

    home.key
    |> Instance.creatures_in_range(at, reach)
    |> Enum.filter(&(&1.entity.creature_id == creature_id and &1.ai.state != :dead))
  end

  def count(home, creature_id), do: length(units(home, creature_id))

  @doc "The spells that are on the player, each once (an aura is one of its effects)."
  def auras(home),
    do:
      for(
        {_, aura} <- :sys.get_state(home.pid).player_info[home.player][:auras] || %{},
        uniq: true,
        do: aura.spell4_id
      )

  def has?(home, spell), do: spell in auras(home)

  @doc "The crowd control that is on the player, as {spell, CCStates row}."
  def held(home),
    do:
      for(
        {_, %{cc_state: cc} = aura} when is_integer(cc) <-
          :sys.get_state(home.pid).player_info[home.player][:auras] || %{},
        do: {aura.spell4_id, cc}
      )

  def go(home, position), do: Instance.player_moved(home.key, home.player, position, nil)

  @doc "Go to a unit (one of `node/2` or `units/3`) and use it."
  def use_unit(home, %{entity: entity}), do: use_unit(home, entity)

  def use_unit(home, %{guid: guid, position: at}) do
    go(home, at)
    Instance.activate_unit(home.key, home.player, guid)
  end

  @doc "Open a unit's window and answer it (1 yes, 0 no)."
  def answer(home, unit, response) do
    guid = Map.get(unit, :guid) || unit.entity.guid
    cast_id = open(home, unit, guid, 4)
    Instance.client_side_interaction(home.key, home.player, cast_id, 3)
    Instance.client_side_interaction(home.key, home.player, cast_id, response)
  end

  # (a press during the global cooldown of the last one starts nothing: it is pressed again)
  defp open(_home, _unit, guid, 0), do: flunk("no ServerSpellStart at #{guid}")

  defp open(home, unit, guid, tries) do
    flush_spell_starts()
    use_unit(home, unit)

    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        %{server_unique_id: id, primary_target_id: ^guid} = SpellPacketDecode.start(bin)
        id
    after
      1_000 -> open(home, unit, guid, tries - 1)
    end
  end

  defp flush_spell_starts do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, _}} -> flush_spell_starts()
    after
      0 -> :ok
    end
  end

  def log(home), do: Enum.map(Instance.scripts(home.key, :log), & &1.action)

  @doc "Run a hook of the script named `name` now."
  def trigger(home, name, hook, args) do
    %{id: id} = Enum.find(Instance.scripts(home.key, :list), &(&1.name == name))
    Instance.scripts(home.key, {:trigger, id, hook, args})
  end

  @doc "The message a unit is created with."
  def packet(home, guid),
    do: ServerEntityCreate.from_creature(Instance.get_creature(home.key, guid))

  @doc "The socket of the home's plot, by which the client knows whose residence a unit is in."
  def socket(home, owner),
    do:
      Plugs.plot_socket_id(BezgelorDb.Housing.get_by_owner(owner.id).property_info_id, home.plot)
end
