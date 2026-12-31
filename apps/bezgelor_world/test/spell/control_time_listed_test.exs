defmodule BezgelorWorld.Spell.ControlTimeListedTest do
  @moduledoc """
  A crowd control's ServerSpellGo entry states the time the state will hold its unit. The client times the buff's
  icon, the crowd-control bar and the Stun breakout by it (WildStar64.exe 0x1405d6880), and no later message shortens
  the icon (0x14053f620 keeps the longer time). Checked for each cause: the unit's CC duration factor
  (`Spell.CCResilience`), the shorter second and third Taunt and Detaunt (`Spell.DiminishingReturns`), and a state
  that does not land at all. The second Plasma Blast of Tier 4 (49860) on a foe showed 6 s and ended after 4.5 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{AuraEffects, DiminishingReturns, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @viewer 1
  # "Generic Pacify" and "Generic Taunt": one 12 s row each on the primary target, no cast time.
  @pacify {36_254, 14}
  @taunt {36_257, 13}
  # "Warrior - Plasma Blast - Tier 5": a 6 s Taunt in its telegraph.
  @plasma_blast 49_860
  # A Daze (23) of 2 s, and a Root (2) of 3 s after a cast of 2 s, on the primary target.
  @daze {40_364, 23, 2_000}
  @root {2_109, 2, 3_000}
  @cc_duration_modifier 165

  describe "the rule, for each of the client's 28 states" do
    for cc <- 0..27 do
      test "state #{cc}: the entry has the time of the aura, shortened or lengthened" do
        for factor <- [0.5, 1.0, 1.5] do
          {[entry], [aura]} =
            put_on(unquote(cc), %{properties: %{@cc_duration_modifier => factor}})

          assert aura.duration == trunc(4_000 * factor)
          assert entry.time_remaining == aura.duration
        end
      end
    end

    test "a state that lasts until removed is listed so" do
      {[entry], [aura]} =
        put_on(2, %{properties: %{@cc_duration_modifier => 0.5}}, %{durationTime: 0, flags: 2})

      assert aura.duration == 0
      assert entry.time_remaining == -1
    end

    test "a refused Taunt is not listed, and the zone still hears of it, to log why" do
      assert {[], [%{cc_state: 13}]} = put_on(13, %{cc_next: %{13 => :refused}})
      assert {[_], [_]} = put_on(14, %{cc_next: %{13 => :refused}})
    end
  end

  test "what the next Taunt keeps is what the zone then gives it" do
    aura = %{cc_state: 13, duration: 6_001}

    Enum.reduce([0, 1_000, 2_000, 3_000, 9_999, 10_000, 11_000, 25_000], %{}, fn now, history ->
      expected =
        DiminishingReturns.expected(aura, %{cc_next: DiminishingReturns.next(history, now)})

      case DiminishingReturns.apply_aura(history, aura, now) do
        {:ok, landed, history} ->
          assert expected == landed.duration, "at #{now}"
          history

        {:immune, history} ->
          assert expected == :refused, "at #{now}"
          history
      end
    end)
  end

  test "a script's taunt_immune creature refuses the next Taunt, not the next Detaunt" do
    creature = %{entity: %{guid: 1}, script_flags: %{taunt_immune: true}}
    assert %{cc_next: %{13 => :refused} = next} = unit(creature)
    refute is_map_key(next, 14)
    assert %{cc_next: next} = unit(%{creature | script_flags: %{}})
    assert next == %{}
  end

  describe "in a zone, by the packets sent" do
    setup do
      {zone, world_id} = start_zone()
      player = enter_player(zone, @viewer, position: @pos, level: 50, health: 1_000_000)
      foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), level: 50, health: 100_000_000)
      view(foe, zone_state(zone).player_info[player].connection)
      %{zone: zone, world_id: world_id, player: player, foe: foe}
    end

    for {name, {spell, cc}} <- [Taunt: @taunt, Detaunt: @pacify] do
      test "a creature's #{name}s from players are listed 12, 9 and 6 s; the fourth is refused and not listed",
           ctx do
        for {time, n} <- Enum.with_index([12_000, 9_000, 6_000], 1) do
          cast(ctx.zone, ctx.player, {:spell4, unquote(spell)}, ctx.foe, n)
          assert landed(ctx.foe, unquote(cc)) == time
          assert held(ctx.zone, ctx.foe, unquote(cc)) == time
        end

        cast(ctx.zone, ctx.player, {:spell4, unquote(spell)}, ctx.foe, 4)
        refute_listed(ctx.zone, ctx.foe, unquote(cc))
      end

      test "a player's #{name}s from a creature are listed 12, 9 and 6 s; the fourth is refused and not listed",
           ctx do
        for time <- [12_000, 9_000, 6_000] do
          creature_cast(ctx, unquote(spell), ctx.player)
          assert landed(ctx.player, unquote(cc)) == time
          assert held(ctx.zone, ctx.player, unquote(cc)) == time
        end

        creature_cast(ctx, unquote(spell), ctx.player)
        refute_listed(ctx.zone, ctx.player, unquote(cc))
      end
    end

    test "a second Warrior's Plasma Blast on the same foe is listed with the 4.5 s its Taunt holds",
         ctx do
      second =
        enter_player(ctx.zone, 2, position: @pos, level: 50, health: 1_000_000, report: false)

      for {warrior, time} <- [{ctx.player, 6_000}, {second, 4_500}] do
        cast(ctx.zone, warrior, {:spell4, @plasma_blast}, ctx.foe)
        assert landed(ctx.foe, 13) == time
        assert held(ctx.zone, ctx.foe, 13) == time
      end
    end

    # Plasma Blast is ready every 15 s and the window is 10 s, so its own next press is whole again; Atomic Surge
    # (Tier 5, a 4 s Taunt) right after it is the second Taunt in the window.
    test "one Warrior's Atomic Surge after a Plasma Blast on a training dummy is listed with the 3 s its Taunt holds",
         ctx do
      dummy =
        spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0),
          creature_id: 65_805,
          level: 50,
          health: 100_000_000
        )

      view(dummy, zone_state(ctx.zone).player_info[ctx.player].connection)
      cast(ctx.zone, ctx.player, {:spell4, @plasma_blast}, dummy)
      assert landed(dummy, 13) == 6_000

      # (a press within the global cooldown is refused)
      eventually(fn ->
        cast(ctx.zone, ctx.player, {:spell4, 49_528}, dummy, 2)
        length(creature(ctx.zone, dummy).cc_dr[13]) == 2
      end)

      assert landed(dummy, 13) == 3_000
    end

    for {name, {spell, cc, full}} <- [Daze: @daze, Root: @root], factor <- [0.5, 1.5] do
      test "a #{name} on a player with a CC duration factor of #{factor} is listed with the time it holds",
           ctx do
        :ok =
          Instance.update_entity(
            ctx.zone,
            ctx.player,
            &Map.put(&1, :properties, %{@cc_duration_modifier => unquote(factor)})
          )

        creature_cast(ctx, unquote(spell), ctx.player)
        assert landed(ctx.player, unquote(cc)) == trunc(unquote(full) * unquote(factor))
      end

      test "a #{name} on a creature with a CC duration factor of #{factor} is listed with the time it holds",
           ctx do
        :ok =
          Instance.update_creature(ctx.zone, ctx.foe, fn c ->
            put_in(c, [:entity, Access.key(:properties), @cc_duration_modifier], unquote(factor))
          end)

        cast(ctx.zone, ctx.player, {:spell4, unquote(spell)}, ctx.foe)
        assert landed(ctx.foe, unquote(cc)) == trunc(unquote(full) * unquote(factor))
      end
    end
  end

  # -- the rule --

  defp put_on(cc, unit, row \\ %{}) do
    target =
      Map.merge(
        %{
          guid: 2,
          type: :creature,
          entity_type: 0,
          faction: 171,
          level: 50,
          properties: %{},
          position: @pos
        },
        unit
      )

    caster = %{
      guid: 1,
      type: :player,
      entity_type: 20,
      faction: 166,
      level: 50,
      properties: %{},
      position: @pos
    }

    t = %{unit: target, flags: 2, effects: []}

    effect =
      Map.merge(
        %{
          id: 1,
          effectType: 4,
          targetFlags: 2,
          dataBits00: cc,
          durationTime: 4_000,
          flags: 0,
          tickTime: 0
        },
        row
      )

    {[t], actions, _} = AuraEffects.apply(effect, 77, t, 0, %{id: 1}, caster, {[t], [], []})
    {t.effects, for({:apply_aura, 2, aura} <- actions, do: aura)}
  end

  defp unit(creature_state) do
    entity =
      Map.merge(
        %{
          creature_id: nil,
          level: 50,
          position: @pos,
          rotation: {0.0, 0.0, 0.0},
          health: 1,
          max_health: 1,
          faction: 171
        },
        creature_state.entity
      )

    creature_state
    |> Map.put(:entity, entity)
    |> Map.put(:ai, BezgelorCore.AI.new(@pos))
    |> Unit.from_creature()
  end

  # -- the zone --

  # The zone's own message for a creature's cast.
  defp creature_cast(%{zone: {world, instance}, foe: foe}, spell4_id, target),
    do:
      send(
        GenServer.whereis(Instance.via_tuple(world, instance)),
        {:creature_delayed_cast, foe,
         %{spell4_id: spell4_id, target_id: target, user_initiated: false}}
      )

  # The time the next state `cc` to land on `unit` was listed with: its ServerEntityCCStateSet names the effect.
  defp landed(unit, cc, listed \\ %{}) do
    receive do
      {:sent, @viewer, :server_spell_go, data} ->
        landed(unit, cc, Map.merge(listed, listed_on(unit, data)))

      {:sent, @viewer, :server_entity_cc_state_set, data} ->
        case cc_set(data) do
          {^unit, ^cc, effect} ->
            Map.get_lazy(listed, effect, fn -> listed_later(unit, effect) end)

          _ ->
            landed(unit, cc, listed)
        end
    after
      10_000 -> flunk("state #{cc} did not land on #{unit}")
    end
  end

  # (a creature's cast may send the state before the ServerSpellGo)
  defp listed_later(unit, effect) do
    receive do
      {:sent, @viewer, :server_spell_go, data} ->
        Map.get_lazy(listed_on(unit, data), effect, fn -> listed_later(unit, effect) end)
    after
      10_000 -> flunk("effect #{effect} on #{unit} was never listed")
    end
  end

  defp listed_on(unit, data) do
    for %{unit_id: ^unit} = t <- SpellPacketDecode.go(data).targets,
        e <- t.effects,
        into: %{},
        do: {e.effect_unique_id, e.time_remaining}
  end

  # The refusal is in the combat log (result 9), and no ServerSpellGo listed the state's row on the unit. A cast sends all
  # its packets in one step of the zone, so once the zone has answered a call the connection has them, ahead of `:marker`.
  defp refute_listed(zone, unit, cc) do
    receive do
      {:sent, @viewer, :server_combat_log, data} ->
        if refused?(data, unit, cc) do
          connection =
            zone_state(zone).player_info[BezgelorCore.EntityId.player(@viewer)].connection

          BezgelorProtocol.Connection.send_packet(connection, :marker, <<>>)
          refute_listed_before_marker(unit)
        else
          refute_listed(zone, unit, cc)
        end

      {:sent, @viewer, :server_spell_go, data} ->
        assert listed_on(unit, data) == %{}
        refute_listed(zone, unit, cc)
    after
      10_000 -> flunk("the fourth was not refused")
    end
  end

  defp refute_listed_before_marker(unit) do
    receive do
      {:sent, @viewer, :marker, _} ->
        :ok

      {:sent, @viewer, :server_spell_go, data} ->
        assert listed_on(unit, data) == %{}
        refute_listed_before_marker(unit)
    after
      10_000 -> flunk("the marker did not come")
    end
  end

  # CombatLogCCState: type 6 bits, state 5, removed 1, interrupt armor u32, result 4, diminishing returns 14, caster, target.
  defp refused?(data, unit, cc) do
    r = PacketReader.new(data)

    with {:ok, 1, r} <- PacketReader.read_bits(r, 6),
         {:ok, ^cc, r} <- PacketReader.read_bits(r, 5),
         {:ok, 0, r} <- PacketReader.read_bits(r, 1),
         {:ok, _armor, r} <- PacketReader.read_uint32(r),
         {:ok, 9, r} <- PacketReader.read_bits(r, 4),
         {:ok, _dr, r} <- PacketReader.read_bits(r, 14),
         {:ok, _caster, r} <- PacketReader.read_uint32(r),
         {:ok, ^unit, _r} <- PacketReader.read_uint32(r) do
      true
    else
      _ -> false
    end
  end

  defp cc_set(data) do
    r = PacketReader.new(data)
    {:ok, unit, r} = PacketReader.read_uint32(r)
    {:ok, cc, r} = PacketReader.read_bits(r, 5)
    {:ok, effect, _r} = PacketReader.read_uint32(r)
    {unit, cc, effect}
  end

  # How long the server holds the unit in the state put on it last.
  defp held(zone, guid, cc) do
    state = zone_state(zone)
    holder = state.player_info[guid] || state.zone_creatures.creatures[guid]

    holder.auras
    |> Map.values()
    |> Enum.filter(&(&1[:cc_state] == cc))
    |> Enum.max_by(& &1.effect_unique_id)
    |> Map.fetch!(:duration)
  end
end
