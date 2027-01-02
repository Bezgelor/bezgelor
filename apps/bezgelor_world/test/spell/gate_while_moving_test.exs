defmodule BezgelorWorld.Spell.GateWhileMovingTest do
  @moduledoc """
  Gate (Spellslinger, Spell4Base 20325) stuns the foes on its path also when it is pressed on the run (GitHub #1230).

  Its stun is a Proxy at 140 ms, before its ForcedMove at 200 ms, and lies on the path from where Gate was pressed
  (`BezgelorWorld.Spell.Caster`, `pre_move_origin`). The path is cut to where a blink landed, when it stopped at a wall.
  A step of the player's own within the 140 ms was taken for such a blink, and the path was cut to that step.

  The stuns are read from the packets (the targets of the stun's ServerSpellGo) and the foes stand still, so a zone that
  stalls for seconds changes nothing. A real zone, real timers; the player moves by the bytes the client sends (ClientEntityCommand: SetTime, SetPosition,
  SetRotation), read by the world's own handler.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.SpatialGrid
  alias BezgelorData.Store
  alias BezgelorProtocol.Handler.EntityCommandHandler
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @pos {1000.0, 10.0, 1000.0}
  @yaw 0.0
  @gate 20_325
  @gate_stun 16_838
  @quarter :math.pi() / 2
  # The Control Panel into the Wreck of the Novus: its activate spell has a bar of 2 s.
  @panel 35_175

  # Tier index 1, 5 and 9 are the displayed Tiers 0, 4 and 8.
  @tiers [1, 5, 9]

  # A step of 2.7 m: a run of 7 m/s for the 140 ms before the stun and the 250 ms since the last report.
  @step 2.7
  @walks [
    standing: nil,
    forward: 0.0,
    left: @quarter,
    right: -@quarter,
    back: 2 * @quarter
  ]

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # The path is 1 to 20 m ahead and 2 m to each side (4 m until squares and rectangles are read as whole sizes), and a
  # foe is in it up to about a metre past its edge. `right`, `left` and `end` are in the path from where Gate was
  # pressed, but not in one from a step away from them, whatever the width; `past` only in one from a step ahead.
  for {walk, side} <- @walks, tier <- @tiers do
    test "tier index #{tier}, #{walk}: Gate stuns the foes on the path it was pressed along, and nobody else",
         ctx do
      {start, after_press} = steps(unquote(side))
      {guid, state} = enter(ctx, start)
      state = client_moves(state, @pos)

      foes = [
        near: foe(ctx, 4.0),
        right: foe(ctx, 10.0, -3.0),
        left: foe(ctx, 10.0, 3.0),
        end: foe(ctx, 20.5),
        behind: foe(ctx, -6.0),
        beside: foe(ctx, 10.0, 9.0),
        past: foe(ctx, 22.5)
      ]

      press(ctx, guid, unquote(tier))
      # The step the client reports while the stun waits for its 140 ms.
      if after_press != @pos, do: client_moves(state, after_press)
      assert stunned(unquote(tier), foes) == [:near, :right, :left, :end]
    end
  end

  test "7 m of a run that a stalled link delivers at once does not cut the path", ctx do
    {guid, state} = enter(ctx, @pos)
    foes = [far: foe(ctx, 16.0)]

    press(ctx, guid, 1)

    for d <- [1.75, 3.5, 5.25, 7.0],
        reduce: state,
        do: (state -> client_moves(state, ahead(@pos, @yaw, d)))

    assert stunned(1, foes) == [:far]
  end

  test "a blink of a player who turned just before it says nothing about a wall on the pressed path",
       ctx do
    {guid, state} = enter(ctx, @pos)
    foes = [near: foe(ctx, 4.0), far: foe(ctx, 18.0)]

    press(ctx, guid, 1)
    client_moves(state, ahead(@pos, @yaw + @quarter / 2, 20.0))
    assert stunned(1, foes) == [:near, :far]
  end

  test "a blink into a wall stuns nobody behind that wall, also when the player runs on", ctx do
    {guid, state} = enter(ctx, @pos)
    foes = [near: foe(ctx, 5.0), behind_wall: foe(ctx, 16.0)]

    press(ctx, guid, 1)
    state = client_moves(state, ahead(@pos, @yaw, 9.0))
    client_moves(state, ahead(ahead(@pos, @yaw, 9.0), @quarter, 3.5))
    assert stunned(1, foes) == [:near]
  end

  test "a wall met on the run cuts the path too: the blink is the long step", ctx do
    {guid, state} = enter(ctx, @pos)
    foes = [near: foe(ctx, 5.0), behind_wall: foe(ctx, 16.0)]

    press(ctx, guid, 1)
    state = client_moves(state, ahead(@pos, @yaw + @quarter, 1.0))
    client_moves(state, ahead(ahead(@pos, @yaw + @quarter, 1.0), @yaw, 9.0))
    assert stunned(1, foes) == [:near]
  end

  # The server moves the player back between the press and the stun, and the client's next report, from where the player
  # was, is a long step that ends 3 m ahead of the press. That is no blink into a wall.
  test "a landing hardly ahead of the press, after the server pulled the player back, does not cut the path", ctx do
    {guid, state} = enter(ctx, @pos)
    foes = [near: foe(ctx, 10.0), far: foe(ctx, 18.0)]

    press(ctx, guid, 1)
    pull(ctx.zone, guid, ahead(@pos, @yaw, -10.0))
    client_moves(state, ahead(@pos, @yaw, 3.0))
    assert stunned(1, foes) == [:near, :far]
    assert caster(ctx, guid).blinked, "the step back was not taken for a blink: this test shows nothing"
  end

  # -- the forms of a movement (`t:BezgelorWorld.Spell.Caster.motion/0`) -----------------------------------------------

  test "a blink is noted from every form of a movement, a step of a run from none" do
    blink = {1_000, @pos, ahead(@pos, @yaw, 9.0)}
    step = {1_000, @pos, ahead(@pos, @yaw, @step)}
    carried = fn _unit -> false end

    for more <- [[], [nil], [carried], [nil, %{}], [carried, %{swimming: false, flags: nil}]] do
      parts = 3 + length(more)
      assert noted(blink, more) == {1_000, elem(blink, 2)}, "a blink told in #{parts} parts was not noted"
      assert noted(step, more) == nil, "a step told in #{parts} parts was taken for a blink"
    end
  end

  test "the zone notes a blink while the player's use of a unit is pending", ctx do
    {guid, _state} = enter(ctx, @pos)
    panel = spawn_creature(ctx.world_id, @pos, creature_id: @panel)
    landing = ahead(@pos, @yaw, 9.0)

    Instance.activate_unit(ctx.zone, guid, panel, :cast, 1)
    eventually(fn -> using_unit?(ctx, guid) end, 5_000, "the use of the panel is not pending")
    assert caster(ctx, guid).blinked == nil

    move(ctx.zone, guid, landing, @yaw)
    assert {_at, ^landing} = caster(ctx, guid).blinked
  end

  defp noted(motion, more) do
    motion = List.to_tuple(Tuple.to_list(motion) ++ more)
    {caster, _actions} = Caster.moved(Caster.new(), 1, motion)
    caster.blinked
  end

  defp caster(ctx, guid), do: zone_state(ctx.zone).player_info[guid].caster

  defp using_unit?(ctx, guid),
    do: Enum.any?(caster(ctx, guid).pending, fn {_id, cast} -> (cast[:activate_unit] || 0) > 0 end)

  # As the zone puts a player somewhere by a ForcedMove (`Zone.Instance`, `forced_move/3`): no movement of their own.
  defp pull({world_id, instance}, guid, position) do
    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world_id, instance)), fn state ->
      %{
        state
        | entities: Map.update!(state.entities, guid, &%{&1 | position: position}),
          spatial_grid: SpatialGrid.update(state.spatial_grid, guid, position)
      }
    end)
  end

  # -- the player's client ---------------------------------------------------------------------------------------------

  # Where the walk comes from before the press, and where its next report puts the player.
  defp steps(nil), do: {@pos, @pos}
  defp steps(side), do: {ahead(@pos, @yaw + side, -@step), ahead(@pos, @yaw + side, @step)}

  defp enter(ctx, position) do
    guid = enter_player(ctx.zone, 1, class: 7, level: 50, position: position, yaw: @yaw)
    {guid, connection(ctx.zone, guid, position)}
  end

  defp connection({world_id, instance}, guid, position) do
    %{
      session_data: %{
        world_id: world_id,
        instance_id: instance,
        entity_guid: guid,
        entity: %BezgelorCore.Entity{
          guid: guid,
          type: :player,
          position: position,
          rotation: {@yaw, 0.0, 0.0}
        }
      }
    }
  end

  defp client_moves(state, position) do
    {:ok, state} = EntityCommandHandler.handle(move_payload(position), state)
    state
  end

  # SetTime (0), SetPosition (2), SetRotation (14).
  defp move_payload(position) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(1)
    |> PacketWriter.write_uint32(3)
    |> PacketWriter.write_bits(0, 5)
    |> PacketWriter.write_uint32(1)
    |> PacketWriter.write_bits(2, 5)
    |> vec3(position)
    |> PacketWriter.write_bits(0, 1)
    |> PacketWriter.write_bits(14, 5)
    |> vec3({@yaw, 0.0, 0.0})
    |> PacketWriter.write_bits(0, 1)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  defp vec3(w, {x, y, z}), do: Enum.reduce([x, y, z], w, &PacketWriter.write_float32(&2, &1))

  # -- the fight -------------------------------------------------------------------------------------------------------

  # A foe that stays where it stands and leaves the player alone, `ahead` of the press and `left` of its path.
  defp foe(ctx, ahead, left \\ 0.0) do
    position = @pos |> ahead(@yaw, ahead) |> ahead(@quarter, left)
    guid = spawn_creature(ctx.world_id, position, level: 50, health: 50_000_000)

    :ok =
      Instance.update_creature(
        ctx.zone,
        guid,
        &Map.put(&1, :script_flags, %{passive: true, stationary: true})
      )

    guid
  end

  # Press Gate and return once it has gone off (its ServerSpellGo): its stun waits for 140 ms from there.
  defp press(ctx, guid, tier) do
    flush_sent()
    gate = spell(@gate, tier)
    cast(ctx.zone, guid, {:spell4, gate})
    go_of(gate)
  end

  # Which of the foes the ServerSpellGo of `tier`'s stun names.
  defp stunned(tier, foes) do
    struck = go_of(spell(@gate_stun, tier)).target_ids
    for {name, guid} <- foes, guid in struck, do: name
  end

  defp go_of(spell4_id, cast_id \\ nil) do
    receive do
      {:sent, 1, :server_spell_start, data} ->
        start = SpellPacketDecode.start(data)

        go_of(
          spell4_id,
          if(start.spell4_id == spell4_id, do: start.server_unique_id, else: cast_id)
        )

      {:sent, 1, :server_spell_go, data} when cast_id != nil ->
        go = SpellPacketDecode.go(data)
        if go.server_unique_id == cast_id, do: go, else: go_of(spell4_id, cast_id)
    after
      30_000 -> flunk("no ServerSpellGo of #{spell4_id} within 30 s")
    end
  end

  defp spell(base, tier) do
    {:ok, %{id: id}} = Store.get_spell4_for_tier(base, tier)
    id
  end
end
