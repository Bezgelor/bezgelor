defmodule BezgelorWorld.Spell.SpatialShiftTest do
  @moduledoc """
  The Spellslinger's Spatial Shift (Spell4Base 16454), cast in a running zone: "Position Swap a foe
  and apply a Disorient. Destroys $(eff=53673.data03rawint) Interrupt Armor" (text 196088).

  Client rows of tier 1: Spell4 30006 has a PositionSwitch (CCStateSet 77340, state 19, delay 300 ms,
  dataBits03 0) and a Proxy of 30008 (77342, delay 300 ms), whose rows are an Interrupt (216100,
  state 22, dataBits03 0) and the Disorient (53673, state 11, 6 s, dataBits03 1).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Auras, Caster, InterruptArmor}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @shift 16_454
  @kick 38_017
  @spellslinger 7
  @disorient 11
  @pos {1000.0, 10.0, 1000.0}
  @foe_pos {1000.0, 10.0, 985.0}

  setup do
    packet_log(false)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # A connection that also reports a carry (`Teleport.carried/3` moves the player's own client).
  defp connection_with_carry(id) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, id, opcode, data})
          {:server_carried, position, _opts} -> send(test, {:carried, id, position})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp slinger(ctx, opts \\ []) do
    id = System.unique_integer([:positive])

    guid =
      enter_player(
        ctx.zone,
        id,
        Keyword.merge(
          [
            class: @spellslinger,
            level: 50,
            position: @pos,
            health: 100_000,
            connection: connection_with_carry(id)
          ],
          opts
        )
      )

    ^guid = EntityId.player(id)
    {id, guid}
  end

  defp foe(ctx, opts \\ []) do
    guid =
      spawn_creature(ctx.world_id, @foe_pos, [health: 50_000_000, level: 50] ++ opts)

    # It keeps its place: what moves it in these tests is the swap.
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :run_speed, 0.0))
    guid
  end

  defp armor(ctx, guid), do: Map.get(creature(ctx.zone, guid), :interrupt_armor)

  defp disorient(ctx, guid) do
    ctx.zone
    |> creature(guid)
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find(&(Map.get(&1, :cc_state) == @disorient))
  end

  defp near?({x, _, z}, {px, _, pz}), do: abs(x - px) < 1.0 and abs(z - pz) < 1.0

  defp foe_at(ctx, guid), do: creature(ctx.zone, guid).entity.position
  defp row(spell4_id, id), do: Enum.find(Store.get_spell4_effects(spell4_id), &(&1.id == id))

  test "the client rows: the swap and the Interrupt hold 0 armor, the Disorient holds the tooltip's 1" do
    assert %{dataBits00: 19, targetFlags: 2, delayTime: 300} = swap = row(30_006, 77_340)
    assert %{dataBits00: 22} = interrupt = row(30_008, 216_100)
    assert %{dataBits00: 11, dataBits03: 1, durationTime: 6_000} = disorient = row(30_008, 53_673)

    assert Enum.map([swap, interrupt, disorient], &InterruptArmor.points/1) == [0, 0, 1]
  end

  test "a row takes the armor it holds, none for 0" do
    assert InterruptArmor.points(%{dataBits00: 19, dataBits03: 1}) == 1
    assert InterruptArmor.points(%{dataBits00: 22, dataBits03: 2}) == 2
    assert InterruptArmor.points(%{dataBits00: 0, dataBits03: 0}) == 0
    assert InterruptArmor.points(%{dataBits00: 19, dataBits03: 0xFFFF_FFFF}) == 1
  end

  test "the caster and a foe without armor change places, and the foe is Disoriented for 6 s",
       ctx do
    {id, player} = slinger(ctx)
    foe = foe(ctx)

    cast(ctx.zone, player, @shift, foe)

    assert_receive {:carried, ^id, to}, 2_000
    assert near?(to, @foe_pos), "the caster's own client was sent to #{inspect(to)}"
    aura = eventually(fn -> disorient(ctx, foe) end, 2_000, "no Disorient on the foe")
    assert aura.duration == 6_000

    at = player(ctx.zone, player).position
    assert near?(at, @foe_pos), "the caster is at #{inspect(at)}, not in the foe's place"
    at = foe_at(ctx, foe)
    assert near?(at, @pos), "the foe is at #{inspect(at)}, not in the caster's place"
    refute_received {:carried, ^id, _}
  end

  # A Disorient stops no cast (`InterruptArmor.stops_cast?/1`): Spatial Shift interrupts by its PositionSwitch and by
  # the Interrupt row that stands beside the Disorient at every tier.
  test "it stops the foe's cast, swaps and Disorients", ctx do
    {id, player} = slinger(ctx)
    foe = foe(ctx)
    channel(ctx, foe, player)

    cast(ctx.zone, player, @shift, foe)

    assert_receive {:carried, ^id, _}, 2_000
    eventually(fn -> disorient(ctx, foe) end, 2_000, "no Disorient on the foe")
    refute foe_casts?(ctx, foe), "Spatial Shift left the foe its cast"
    assert near?(foe_at(ctx, foe), @pos)
  end

  for {spell4_id, tier} <- Enum.with_index([30_008 | Enum.to_list(51_664..51_671)], 1) do
    test "tier #{tier}: the Interrupt beside the Disorient stops a cast without the swap (#{spell4_id})",
         ctx do
      states =
        for %{effectType: 4} = row <- Store.get_spell4_effects(unquote(spell4_id)),
            do: Map.get(row, :dataBits00, 0)

      assert Enum.sort(states) == [@disorient, 22]

      {_id, player} = slinger(ctx)
      foe = foe(ctx)
      channel(ctx, foe, player)

      cast(ctx.zone, player, {:spell4, unquote(spell4_id)}, foe)

      eventually(fn -> disorient(ctx, foe) end, 2_000, "no Disorient on the foe")
      refute foe_casts?(ctx, foe), "the Interrupt left the foe its cast"
      assert near?(foe_at(ctx, foe), @foe_pos)
    end
  end

  # The Levian Bay adventure's own Spatial Shift has no Interrupt row beside its Disorient (76544). Its base spell
  # 76543 has the PositionSwitch, which stops the cast.
  test "the adventure's Spatial Shift stops the foe's cast by its PositionSwitch", ctx do
    {id, player} = slinger(ctx)
    foe = foe(ctx)
    channel(ctx, foe, player)

    cast(ctx.zone, player, {:spell4, 76_543}, foe)

    assert_receive {:carried, ^id, _}, 2_000
    refute foe_casts?(ctx, foe), "the adventure's Spatial Shift left the foe its cast"
    eventually(fn -> disorient(ctx, foe) end, 2_000, "no Disorient on the foe")
  end

  # Dagun's Gnashing Teeth, a channel of 3.6 s.
  @gnashing_teeth 34_564
  defp channel(ctx, foe, target) do
    {world, instance} = ctx.zone

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
      unit = Instance.spell_world(state).unit.(foe)
      request = %{spell4_id: @gnashing_teeth, target_id: target, user_initiated: false}

      {caster, _actions} =
        Caster.cast(Caster.new(), request, unit, System.monotonic_time(:millisecond))

      put_in(state.creature_casters[foe], caster)
    end)

    assert foe_casts?(ctx, foe), "the foe's channel did not start"
  end

  defp foe_casts?(ctx, foe), do: Caster.under_way?(zone_state(ctx.zone).creature_casters[foe])

  test "the swap comes at its row's 300 ms, from where both stand then", ctx do
    {id, player} = slinger(ctx)
    foe = foe(ctx)
    {x, y, z} = @pos
    stepped = {x + 4.0, y, z}

    cast(ctx.zone, player, @shift, foe)
    # The Go goes out ahead of the delay.
    assert_receive {:sent, ^id, :server_spell_go, _}, 2_000
    at = foe_at(ctx, foe)
    assert near?(at, @foe_pos), "the foe was at #{inspect(at)} before the 300 ms were over"
    move(ctx.zone, player, stepped)

    assert_receive {:carried, ^id, _}, 2_000
    zone_state(ctx.zone)
    at = foe_at(ctx, foe)

    assert near?(at, stepped),
           "the foe is at #{inspect(at)}, not where the caster stood at the swap"
  end

  for {armor, left} <- [{1, 0}, {3, 2}, {5, 4}] do
    test "#{armor} interrupt armor blocks the swap and the Disorient, and loses 1", ctx do
      {id, player} = slinger(ctx)
      foe = foe(ctx, interrupt_armor: unquote(armor))

      cast(ctx.zone, player, @shift, foe)

      eventually(fn -> armor(ctx, foe) end, 2_000, "no armor was taken")
      # (every row has landed; well inside the 5 s in which a point comes back)
      refute_receive {:carried, ^id, _}, 800
      assert armor(ctx, foe) == unquote(left)
      assert near?(player(ctx.zone, player).position, @pos)
      assert near?(foe_at(ctx, foe), @foe_pos)
      assert disorient(ctx, foe) == nil
    end
  end

  test "infinite interrupt armor blocks the swap and loses nothing", ctx do
    {id, player} = slinger(ctx)
    foe = foe(ctx)
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :interrupt_armor, -1))

    cast(ctx.zone, player, @shift, foe)

    refute_receive {:carried, ^id, _}, 1_000
    assert armor(ctx, foe) == -1
    assert near?(foe_at(ctx, foe), @foe_pos)
  end

  test "the combat log: the swap is blocked with no armor taken, the Disorient takes 1", ctx do
    {id, player} = slinger(ctx)
    foe = foe(ctx, interrupt_armor: 3)
    view(foe, zone_state(ctx.zone).player_info[player].connection)
    flush_sent()

    cast(ctx.zone, player, @shift, foe)

    # {state, armor taken, CCStateApplyRulesResult: 6 Blocked, 5 Reduced}
    entries = for {:server_combat_log, data} <- collect(1_200, id), e = cc_entry(data), do: e
    assert Enum.sort(Enum.uniq(entries)) == [{11, 1, 5}, {19, 0, 6}, {22, 0, 6}]
  end

  test "a foe that cannot be moved keeps the caster in place too", ctx do
    {id, player} = slinger(ctx)
    foe = foe(ctx)
    until = System.monotonic_time(:millisecond) + 60_000
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :stand_until, until))

    cast(ctx.zone, player, @shift, foe)

    refute_receive {:carried, ^id, _}, 1_000
    assert near?(player(ctx.zone, player).position, @pos)
    assert near?(foe_at(ctx, foe), @foe_pos)
  end

  test "a foe that dies before the swap lands leaves the caster in place", ctx do
    {id, player} = slinger(ctx)
    foe = foe(ctx)

    cast(ctx.zone, player, @shift, foe)
    assert_receive {:sent, ^id, :server_spell_go, _}, 2_000

    :ok =
      Instance.update_creature(ctx.zone, foe, fn c ->
        %{c | ai: %{c.ai | state: :dead}, entity: %{c.entity | health: 0}}
      end)

    refute_receive {:carried, ^id, _}, 1_000
    assert near?(player(ctx.zone, player).position, @pos)
  end

  test "duellists change places: each one's own client is sent to the other's place", ctx do
    {id, player} = slinger(ctx)
    {rival_id, rival} = slinger(ctx, position: @foe_pos)
    duel(ctx, player, rival)

    cast(ctx.zone, player, @shift, rival)

    assert_receive {:carried, ^id, to}, 2_000
    assert near?(to, @foe_pos), "the caster was sent to #{inspect(to)}"
    assert_receive {:carried, ^rival_id, to}, 2_000
    assert near?(to, @pos), "the rival was sent to #{inspect(to)}"
    assert near?(player(ctx.zone, player).position, @foe_pos)
    assert near?(player(ctx.zone, rival).position, @pos)
  end

  # Deliver the delayed row after the change so scheduling cannot decide
  # which side of the 300 ms boundary is exercised.
  for state <- [:active, :ended, :left] do
    test "Spatial Shift checks both players at impact (#{state})", ctx do
      check_swap(ctx, unquote(state))
    end
  end

  defp check_swap(ctx, status) do
    {id, caster} = slinger(ctx)
    {rival_id, rival} = slinger(ctx, position: @foe_pos)
    duel(ctx, caster, rival)
    {world, instance} = ctx.zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    case status do
      :active ->
        :ok

      :ended ->
        Instance.duel(ctx.zone, rival, :forfeit)
        assert_receive {:sent, ^id, :server_duel_result, _}, 2_000

      :left ->
        assert {:ok, _} = Instance.leave(ctx.zone, rival)
    end

    send(pid, {:spell_impact, caster, rival, [{:swap_positions, caster, rival}], nil})
    snapshot = :sys.get_state(pid)

    if status == :active do
      assert near?(snapshot.entities[caster].position, @foe_pos)
      assert near?(snapshot.entities[rival].position, @pos)
      assert_receive {:carried, ^id, _}, 2_000
      assert_receive {:carried, ^rival_id, _}, 2_000
    else
      assert near?(snapshot.entities[caster].position, @pos)

      if status == :ended,
        do: assert(near?(snapshot.entities[rival].position, @foe_pos)),
        else: refute(Map.has_key?(snapshot.entities, rival))

      refute_received {:carried, ^id, _}
      refute_received {:carried, ^rival_id, _}
    end
  end

  test "a player who is no foe is not swapped", ctx do
    {id, player} = slinger(ctx)
    {other_id, other} = slinger(ctx, position: @foe_pos)

    cast(ctx.zone, player, @shift, other)

    refute_receive {:carried, ^id, _}, 1_000
    refute_received {:carried, ^other_id, _}
  end

  test "another crowd control moves nobody: Kick's Knockdown", ctx do
    {id, player} = slinger(ctx, class: 1)
    foe = foe(ctx)
    beside = ahead(@pos, 0.0, 3.0)

    :ok =
      Instance.update_creature(ctx.zone, foe, &%{&1 | entity: %{&1.entity | position: beside}})

    cast(ctx.zone, player, @kick, foe)

    eventually(fn -> Auras.cc_states(Map.get(creature(ctx.zone, foe), :auras, %{})) != [] end)
    refute_receive {:carried, ^id, _}, 600
    assert near?(player(ctx.zone, player).position, @pos)
    assert near?(foe_at(ctx, foe), beside)
  end

  # A duel between the two, past its countdown.
  defp duel(ctx, a, b) do
    {world_id, instance} = ctx.zone
    Instance.set_target(ctx.zone, a, b)
    Instance.duel(ctx.zone, a, :initiate)
    Instance.duel(ctx.zone, b, :accept)

    duel =
      eventually(fn -> BezgelorWorld.Zone.Duels.duel_of(zone_state(ctx.zone).duels, a) end)

    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance)),
      {:duel_timer, duel.id, :countdown}
    )

    eventually(
      fn -> zone_state(ctx.zone).player_info[a][:duel_opponent] == b end,
      3_000,
      "the duel never started"
    )
  end

  defp cc_entry(data) do
    r = PacketReader.new(data)
    {:ok, type, r} = PacketReader.read_bits(r, 6)

    if type == 1 do
      {:ok, state, r} = PacketReader.read_bits(r, 5)
      {:ok, _removed, r} = PacketReader.read_bits(r, 1)
      {:ok, armor, r} = PacketReader.read_uint32(r)
      {:ok, result, _r} = PacketReader.read_bits(r, 4)
      {state, armor, result}
    end
  end
end
