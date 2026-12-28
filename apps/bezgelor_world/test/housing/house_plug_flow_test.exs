defmodule BezgelorWorld.Housing.HousePlugFlowTest do
  @moduledoc """
  The main house on plot 0 through the real residence zone instance and the
  database: what the client needs to finish a house build.

  The client (`0x1404baf60` / `0x1404bb2f0` -> `0x1405a9a00`) treats BuildState 4
  as a finished plug and any other non-zero state as a build under way, and it
  holds the loading screen until every plot is at rest (`0x1405b19b0`). A house
  recorded as NexusForever's Complete (1) stayed "building, <1 minute left" in
  the client forever, and a residence reloaded with it never left the loading
  screen. These tests pin the messages: Starting (3) while the house builds,
  then 4, never 1; a visitor who arrives meanwhile, or after a restart with an
  old row, gets plots the loading gate accepts.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Housing, HousingDecode, Instances}
  alias BezgelorWorld.Housing.Commands
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @house_plot_info 165
  @house_plug 293
  @yard 531
  # In the residence, on its arrival platform (not in the house: whoever is in it is put out when it changes).
  @inside {1573.5, -707.9, 1322.7}

  setup do
    {:ok, account} =
      Accounts.create_account(
        "house#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "HouseRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    make = fn prefix ->
      {:ok, c} =
        Characters.create_character(account.id, %{
          realm_id: realm.id,
          name: "#{prefix}#{System.unique_integer([:positive])}",
          sex: 0,
          race: 1,
          class: 1,
          faction_id: 166,
          level: 14,
          world_id: @open,
          world_zone_id: 0,
          location_x: 10.0,
          location_y: 20.0,
          location_z: 30.0
        })

      c
    end

    owner = make.("Owner")
    visitor = make.("Visitor")

    env = [
      housing_build_ms: 150,
      housing_buff_tick_ms: 100_000,
      housing_rest_seconds_per_tick: 3600
    ]

    old = for {k, _} <- env, do: {k, Application.get_env(:bezgelor_world, k)}
    Enum.each(env, fn {k, v} -> Application.put_env(:bezgelor_world, k, v) end)

    on_exit(fn ->
      for {k, v} <- old,
          do:
            if(v == nil,
              do: Application.delete_env(:bezgelor_world, k),
              else: Application.put_env(:bezgelor_world, k, v)
            )

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, owner: owner, visitor: visitor, state: state}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  # The owner at home: logged in, in the residence.
  defp at_home(state, owner) do
    state = log_in(state, owner)
    {_packets, state} = Commands.run(["home"], state)
    state = enter_world(state)
    key = state.session_data.zone_key
    {state, key, GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))}
  end

  # A second player in the zone: forwards the packets it is sent as {tag, opcode, data}.
  defp forwarder(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, opcode, data})
          {:run, _from, _ref, _fun} -> :ok
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp join(key, character, conn, position) do
    character = Characters.get_character(character.id)

    entity = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: character.level,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(key, entity, character, conn)
    entity.guid
  end

  defp plug_request(state, rid, plug, operation) do
    Housing.zone_request(state.session_data, {
      :plug,
      %{
        residence: {1, rid},
        plot_info_id: @house_plot_info,
        plug_item_id: plug,
        plug_facing: 2,
        operation: operation,
        contributions: List.duplicate([0, 0, 0, 0, 0], 5)
      }
    })
  end

  defp summary(key),
    do: GenServer.call(Instance.via_tuple(elem(key, 0), elem(key, 1)), {:housing, :summary})

  defp plot0(rid),
    do: BezgelorDb.Repo.get_by(BezgelorDb.Schema.ResidencePlot, residence_id: rid, index: 0)

  # Every packet the visitor was sent since the last drain, each checked by the client oracle.
  defp drain(tag, acc \\ []) do
    receive do
      {^tag, opcode, data} ->
        if housing_opcode?(opcode) and ClientOracle.available?(),
          do: assert(:ok = ClientOracle.accepts?(opcode, data), "#{opcode} rejected")

        drain(tag, [{opcode, data} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp housing_opcode?(opcode),
    do: opcode |> Atom.to_string() |> String.starts_with?("server_housing")

  # The plots messages (decoded) and build state messages, in order.
  defp housing_states(packets) do
    for {op, data} <- packets, op in [:server_housing_plots, :server_housing_build_state] do
      case op do
        :server_housing_plots -> {:plots, HousingDecode.plots(data)}
        :server_housing_build_state -> {:build, HousingDecode.build_state(data)}
      end
    end
  end

  defp plot0_in(packets) do
    for {:plots, plots} <- housing_states(packets),
        p <- plots,
        p.index == 0,
        do: {p.plug, p.state}
  end

  # The ServerHousingPlots of a player's map entry (Housing.Login asks the zone for the snapshot), as the
  # client reads it; the oracle checks the bytes.
  defp entry_plots(rid) do
    {:ok, packets} = Housing.call_zone(rid, :snapshot)

    packet =
      Enum.find(
        packets,
        &match?(%BezgelorProtocol.Packets.World.Housing.ServerHousingPlots{}, &1)
      )

    data = ClientOracle.encode(BezgelorProtocol.Packets.World.Housing.ServerHousingPlots, packet)

    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(:server_housing_plots, data))

    HousingDecode.plots(data)
  end

  test "placing the house: Starting (3) while it builds, then 4; the client never gets 1", %{
    owner: owner,
    visitor: visitor,
    state: state
  } do
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 50_000_000)

    join(key, visitor, forwarder(:visitor), @inside)
    _ = summary(key)

    # The visitor's map entry: the yard at rest (4) on plot 0, the rest empty: the loading gate opens.
    drain(:visitor)
    plots = entry_plots(rid)
    assert %{plug: @yard, state: 4} = Enum.find(plots, &(&1.index == 0))
    assert HousingDecode.loadable?(plots)

    plug_request(state, rid, @house_plug, 1)
    _ = summary(key)

    # Placed: the house is Starting (3) in the plots and the build message.
    assert %{plug_item_id: @house_plug, build_state: 3} = plot0(rid)
    placed = drain_through(:visitor, :server_housing_build_state)
    assert {@house_plug, 3} in plot0_in(placed)
    assert {:build, %{plot_index: 0, stage: 0, state: 3}} in housing_states(placed)

    # The build finishes: 4 in the plots and the build message, stored as 4.
    wait_until(fn -> match?(%{build_state: 4}, plot0(rid)) end, 3_000)
    # The zone stores the finished house first and sends it after that.
    done = drain_through(:visitor, :server_housing_build_state)
    assert {@house_plug, 4} in plot0_in(done)
    assert {:build, %{plot_index: 0, stage: 0, state: 4}} in housing_states(done)

    assert [%{state: 4}] =
             for({:plots, ps} <- housing_states(done), p <- ps, p.index == 0, do: p)
             |> Enum.take(-1)

    # Never NexusForever's Complete (1), for any plot.
    for {:plots, ps} <- housing_states(placed ++ done), p <- ps, do: refute(p.state == 1)
    for {:build, %{state: s}} <- housing_states(placed ++ done), do: refute(s == 1)
  end

  test "a visitor who arrives while the house builds gets plots the loading gate accepts, then the finish",
       %{owner: owner, visitor: visitor, state: state} do
    Application.put_env(:bezgelor_world, :housing_build_ms, 800)
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 50_000_000)

    plug_request(state, rid, @house_plug, 1)
    _ = summary(key)
    assert %{build_state: 3} = plot0(rid)

    join(key, visitor, forwarder(:visitor), @inside)
    _ = summary(key)

    drain(:visitor)
    plots = entry_plots(rid)
    assert %{plug: @house_plug, state: 4} = Enum.find(plots, &(&1.index == 0))
    assert HousingDecode.loadable?(plots)

    # ... and the finish still reaches them.
    wait_until(fn -> match?(%{build_state: 4}, plot0(rid)) end, 4_000)
    finish = drain_through(:visitor, :server_housing_build_state)
    assert {:build, %{plot_index: 0, stage: 0, state: 4}} in housing_states(finish)
  end

  test "a house stored as NexusForever's Complete (1) loads at rest: 4 in the database and in the visitor's plots",
       %{owner: owner, visitor: visitor, state: state} do
    {:ok, residence} = Housing.ensure_residence(owner)
    rid = residence.id
    :ok = Db.put_plot(rid, 0, %{plug_item_id: @house_plug, build_state: 1})

    {_state, key, _pid} = at_home(state, owner)
    join(key, visitor, forwarder(:visitor), @inside)
    _ = summary(key)

    drain(:visitor)
    plots = entry_plots(rid)
    assert %{plug: @house_plug, state: 4} = Enum.find(plots, &(&1.index == 0))
    assert HousingDecode.loadable?(plots)
    assert %{build_state: 4} = plot0(rid)
  end

  # The visitor's packets up to and including the first `opcode` (the forwarder
  # may still be relaying when the zone call returns), each checked by the oracle.
  defp drain_through(tag, opcode, acc \\ []) do
    receive do
      {^tag, op, data} ->
        if housing_opcode?(op) and ClientOracle.available?(),
          do: assert(:ok = ClientOracle.accepts?(op, data), "#{op} rejected")

        acc = [{op, data} | acc]
        if op == opcode, do: Enum.reverse(acc), else: drain_through(tag, opcode, acc)
    after
      5_000 -> flunk("no #{opcode} for #{tag}; got #{inspect(acc |> Enum.reverse() |> Enum.map(&elem(&1, 0)))}")
    end
  end

  # The ServerHousingResidences entries of a batch of packets, decoded as the client reads them.
  defp residences_in(packets),
    do: for({:server_housing_residences, data} <- packets, r <- HousingDecode.residences(data), do: r)

  defp entry_residence(rid) do
    {:ok, packets} = Housing.call_zone(rid, :snapshot)
    packet = Enum.find(packets, &match?(%BezgelorProtocol.Packets.World.Housing.ServerHousingResidences{}, &1))
    data = ClientOracle.encode(BezgelorProtocol.Packets.World.Housing.ServerHousingResidences, packet)

    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(:server_housing_residences, data))

    [residence] = HousingDecode.residences(data)
    residence
  end

  defp residence_row(rid), do: BezgelorDb.Repo.get(BezgelorDb.Schema.Residence, rid)

  # Cozy Cassian House (293) -> HousingResidenceInfo 22: Blue Roof (Cassian) 636,
  # Stairs (Cassian) 634, Door (Small, Cassian) 633, wallpaper 68.
  @cassian %{residence_info_id: 22, roof: 636, entryway: 634, door: 633, wallpaper: 68}

  test "placing the house sends its exterior ahead of the plots: ResidenceInfoId 22, roof, entryway and door",
       %{owner: owner, visitor: visitor, state: state} do
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 50_000_000)

    join(key, visitor, forwarder(:visitor), @inside)
    _ = summary(key)

    # The yard has no HousingResidenceInfo row: nothing to attach.
    assert %{residence_info_id: 0, roof: 0, entryway: 0, door: 0} = entry_residence(rid)
    drain(:visitor)

    plug_request(state, rid, @house_plug, 1)
    _ = summary(key)
    placed = drain_through(:visitor, :server_housing_build_state)

    assert [exterior] = residences_in(placed)
    assert Map.take(exterior, Map.keys(@cassian)) == @cassian

    # Ahead of the plots: the client attaches the parts when plot 0 reaches 4.
    ops = Enum.map(placed, &elem(&1, 0))
    assert Enum.find_index(ops, &(&1 == :server_housing_residences)) <
             Enum.find_index(ops, &(&1 == :server_housing_plots))

    wait_until(fn -> match?(%{build_state: 4}, plot0(rid)) end, 3_000)
    assert Map.take(entry_residence(rid), Map.keys(@cassian)) == @cassian

    # Nothing is written for the defaults: the columns stay "nothing chosen".
    assert %{roof_decor_info_id: 0, entryway_decor_info_id: 0, door_decor_info_id: 0, wallpaper_id: 0} =
             residence_row(rid)
  end

  test "a house stored before the exterior was sent (all parts 0) gets the defaults on entry",
       %{owner: owner, state: state} do
    {:ok, residence} = Housing.ensure_residence(owner)
    rid = residence.id
    :ok = Db.put_plot(rid, 0, %{plug_item_id: @house_plug, build_state: 4})
    assert %{roof_decor_info_id: 0, door_decor_info_id: 0} = residence_row(rid)

    {_state, _key, _pid} = at_home(state, owner)
    assert Map.take(entry_residence(rid), Map.keys(@cassian)) == @cassian
  end

  test "remodel: the player's door is kept, untouched slots (0) keep theirs, a roof for another house is refused",
       %{owner: owner, visitor: visitor, state: state} do
    {:ok, residence} = Housing.ensure_residence(owner)
    rid = residence.id
    :ok = Db.put_plot(rid, 0, %{plug_item_id: @house_plug, build_state: 4})

    {state, key, _pid} = at_home(state, owner)
    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 50_000_000)
    join(key, visitor, forwarder(:visitor), @inside)
    _ = summary(key)
    drain(:visitor)

    remodel = fn fields ->
      Housing.zone_request(
        state.session_data,
        {:remodel,
         Map.merge(
           %{residence: {1, rid}, wallpaper: 0, roof: 0, entryway: 0, door: 0, sky: 0, music: 0, ground: 0, operation: 3},
           fields
         )}
      )

      _ = summary(key)
    end

    # Mechanical Door (Eldan) 655: hook type 36, the Cozy Cassian door's.
    remodel.(%{door: 655})
    assert [changed] = residences_in(drain_through(:visitor, :server_housing_residences))
    assert %{residence_info_id: 22, door: 655, roof: 636, entryway: 634, wallpaper: 68} = changed
    assert %{door_decor_info_id: 655, roof_decor_info_id: 0} = residence_row(rid)

    # The Remodel window sends 0 for every slot the player left alone.
    remodel.(%{})
    assert [%{door: 655, roof: 636}] = residences_in(drain_through(:visitor, :server_housing_residences))
    assert %{door_decor_info_id: 655} = residence_row(rid)

    # Western Roof (13) hangs on another house's hook (type 8): refused, nothing stored.
    remodel.(%{roof: 13})
    assert residences_in(drain(:visitor)) == []
    assert %{roof_decor_info_id: 0, door_decor_info_id: 655} = residence_row(rid)
    assert %{door: 655, roof: 636} = entry_residence(rid)
  end

  test "removing the house puts the yard back at rest (4)", %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    {_, state} = Commands.run(["plug", "0", "#{@house_plug}"], state)
    wait_until(fn -> match?(%{plug_item_id: @house_plug, build_state: 4}, plot0(rid)) end, 3_000)

    plug_request(state, rid, 0, 2)
    _ = summary(key)
    assert %{plug_item_id: @yard, build_state: 4} = plot0(rid)
  end
end
