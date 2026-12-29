defmodule BezgelorWorld.Spell.GateWhileMovingTest do
  @moduledoc """
  Gate (Spellslinger, Spell4Base 20325) stuns the foes on its path also when it is pressed on the run (GitHub #1230).

  Its stun is a Proxy at 140 ms, before its ForcedMove at 200 ms, and lies on the path from where Gate was pressed
  (`BezgelorWorld.Spell.Caster`, `pre_move_origin`). The path is cut to the way a blink went, when it stopped at a wall.
  A step of the player's own within the 140 ms was taken for such a blink, and the path was cut to that step.

  A real zone, real timers; the player moves by the bytes the client sends (ClientEntityCommand: SetTime, SetPosition,
  SetRotation), read by the world's own handler.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.Handler.EntityCommandHandler
  alias BezgelorProtocol.{PacketReader, PacketWriter}

  @moduletag timeout: 180_000

  @pos {1000.0, 10.0, 1000.0}
  @yaw 0.0
  @gate 20_325
  @gate_stun 16_838
  @visuals 25_190
  @quarter :math.pi() / 2

  # Tier index 1, 5 and 9 are the displayed Tiers 0, 4 and 8.
  @tiers [1, 5, 9]

  # A step of 1.2 m: a run of some 9 m/s for the 140 ms before the stun.
  @step 1.2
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

  for {walk, side} <- @walks, tier <- @tiers do
    test "tier index #{tier}, #{walk}: Gate stuns the foes on its path, near and far, and nobody else",
         ctx do
      {start, after_press} = steps(unquote(side))
      guid = enter_player(ctx.zone, 1, class: 7, level: 50, position: start, yaw: @yaw)
      state = connection(ctx.zone, guid, start)
      state = client_moves(state, @pos)

      near = foe(ctx, ahead(@pos, @yaw, 4.0))
      middle = foe(ctx, ahead(@pos, @yaw, 10.0))
      far = foe(ctx, ahead(@pos, @yaw, 18.0))
      behind = foe(ctx, ahead(@pos, @yaw, -6.0))
      beside = foe(ctx, ahead(ahead(@pos, @yaw, 10.0), @quarter, 9.0))
      past = foe(ctx, ahead(@pos, @yaw, 26.0))

      press(ctx, guid, unquote(tier), middle)
      # The step the client reports while the stun waits for its 140 ms.
      if after_press != @pos, do: client_moves(state, after_press)

      stunned =
        stunned(ctx, unquote(tier),
          near: near,
          middle: middle,
          far: far,
          behind: behind,
          beside: beside,
          past: past
        )

      assert stunned == [:near, :middle, :far]
    end
  end

  test "a run reported late, 250 ms of a sprint at once, does not cut the path either", ctx do
    guid = enter_player(ctx.zone, 1, class: 7, level: 50, position: @pos, yaw: @yaw)
    state = connection(ctx.zone, guid, @pos)
    far = foe(ctx, ahead(@pos, @yaw, 18.0))

    press(ctx, guid, 1, far)
    client_moves(state, ahead(@pos, @yaw, 3.5))
    assert stunned(ctx, 1, far: far) == [:far]
  end

  test "a player who runs on after a blink into a wall stuns nobody behind that wall", ctx do
    guid = enter_player(ctx.zone, 1, class: 7, level: 50, position: @pos, yaw: @yaw)
    state = connection(ctx.zone, guid, @pos)
    near = foe(ctx, ahead(@pos, @yaw, 5.0))
    behind_wall = foe(ctx, ahead(@pos, @yaw, 16.0))

    press(ctx, guid, 1, near)
    state = client_moves(state, ahead(@pos, @yaw, 9.0))
    client_moves(state, ahead(ahead(@pos, @yaw, 9.0), @quarter, 1.0))
    assert stunned(ctx, 1, near: near, behind_wall: behind_wall) == [:near]
  end

  # -- the player's client ---------------------------------------------------------------------------------------------

  # Where the walk comes from before the press, and where its next report puts the player.
  defp steps(nil), do: {@pos, @pos}
  defp steps(side), do: {ahead(@pos, @yaw + side, -@step), ahead(@pos, @yaw + side, @step)}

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

  defp foe(ctx, position),
    do: spawn_creature(ctx.world_id, position, level: 50, health: 50_000_000)

  # Press Gate and return once it has gone off (its ServerSpellGo): its stun waits for 140 ms from there.
  defp press(ctx, guid, tier, target) do
    flush_sent()
    {:ok, %{id: id}} = Store.get_spell4_for_tier(@gate, tier)
    cast(ctx.zone, guid, {:spell4, id}, target)
    await(:server_spell_go, fn _ -> true end)
  end

  # Which of the foes hold the stun of `tier`, once Gate's last row, its destination visuals at 200 ms, has gone off.
  defp stunned(ctx, tier, foes) do
    {:ok, %{id: stun}} = Store.get_spell4_for_tier(@gate_stun, tier)
    await(:server_spell_start, &(started_spell(&1) == @visuals))

    for {name, guid} <- foes,
        {_, %{spell4_id: ^stun}} <- Map.get(creature(ctx.zone, guid), :auras, %{}),
        uniq: true,
        do: name
  end

  defp await(opcode, wanted?) do
    receive do
      {:sent, 1, ^opcode, data} -> if wanted?.(data), do: :ok, else: await(opcode, wanted?)
    after
      30_000 -> flunk("no #{opcode} within 30 s")
    end
  end

  defp started_spell(data) do
    {:ok, _cast, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4, _} = PacketReader.read_bits(r, 18)
    spell4
  end
end
