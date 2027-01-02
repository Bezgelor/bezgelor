defmodule BezgelorWorld.Spell.HeldStateComesOffTest do
  @moduledoc """
  A crowd control row with dataBits02 bit 4 stays on in the client when the server says it was "removed" while the client
  still has the spell's effect (WildStar64.exe 0x14045dbf3), as when a hold is ended early. Whether it does so for a hold
  that runs out by itself is not known. Such a state is taken off without that word (`AuraPackets.cc_remove/2`). The
  Loftite Lift of Slimy Feast (71222, Ultimate Protogames) and Divekick's Surge (72088) are two of them.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorWorld.Spell.{AuraEffects, AuraPackets, Auras}

  @moduletag timeout: 180_000

  @me 0x2000_0001
  @boss 0x4000_0001
  @lift 71_222
  @surge 72_088
  # "[TEST] Warrior Boot Strike" of the client's tables: a Knockdown row without the bit.
  @boot_strike 28_187
  @slimy 61_468
  # Savannah Poacher, an ordinary creature.
  @poacher 9_633
  # Rows with the bit that an ability of a player's puts on its caster in the client's tables, their state and their time:
  # the Esper's set bonus, Savage Strike, Acerbic Injection. On a player this server puts only Acerbic Injection's
  # (`AuraEffects`; its 2 s are in combat/acerbic_injection_test.exs), so they are timed on a creature. The fourth such
  # row, Block's (78881, 1 s of Disable), lands on neither a player nor the Poacher, so there is nothing to time.
  @own [{57_234, 2, 6_000}, {57_248, 25, 1_200}, {60_841, 2, 2_000}]
  # A zone looks at its casts and auras this often (`Instance`): what the client is told can be one look off at each end.
  @look_ms 250

  defmodule Lifter do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {creature_id, position}, _ctx),
      do: [{:spawn, creature_id, position, tag: :boss, level: 50, faction: 691}]

    def on_signal(:cast, {boss, spell, player}, _ctx), do: [{:cast, boss, spell, player}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  test "every row with the bit, and no other, is taken off without the word removed" do
    rows = for %{effectType: 4} = row <- BezgelorData.Store.list(:spell4_effects), do: row
    {bit, plain} = Enum.split_with(rows, &(band(Map.get(&1, :dataBits02) || 0, 4) != 0))
    assert length(bit) == 83

    # (Six of the 83 cannot last, having neither a time nor the until-removed flag: 83229, 83329, 83457 and 83477 in state
    # 8, 85447 and 87686. Some others ask for a prerequisite this player does not meet: 42436, 75440, 87619.)
    landed = for row <- bit, aura <- land(row), do: {row.spellId, removed_bit(aura)}
    assert length(landed) > 60
    assert for({spell, 1} <- landed, do: spell) == [], "sent with the word"
    assert Enum.all?([@lift, @surge], &List.keymember?(landed, &1, 0))

    plain = for row <- Enum.take_every(plain, 25), aura <- land(row), do: removed_bit(aura)
    assert length(plain) > 100
    assert Enum.uniq(plain) == [1]
  end

  test "it goes with its own cast and effect, whichever aura of the cast goes first" do
    [aura | _] = for %{effectType: 4} = row <- rows(@lift), aura <- land(row), do: aura
    other = %{aura | effect_unique_id: aura.effect_unique_id + 1, cc_state: nil}

    for order <- [[aura, other], [other, aura]] do
      events = for a <- order, do: {:removed, a, :removed}
      packets = AuraPackets.for_events(@me, events, %{})

      assert [<<unit::little-32, _::binary>> = data] =
               for({:server_entity_cc_state_remove, data} <- packets, do: data)

      assert unit == @me
      assert last_bit(data) == 0
      assert Enum.count(packets, &(elem(&1, 0) == :server_spell_buff_remove)) == 1
    end
  end

  test "a state without the bit is taken off as before" do
    [aura | _] = for %{effectType: 4} = row <- rows(@boot_strike), aura <- land(row), do: aura
    refute Map.get(aura, :outlives_removal)
    assert removed_bit(aura) == 1
  end

  describe "in the zone" do
    setup do
      zone = start_zone(scripts: [{:map, :all, Lifter, nil}])
      player = enter(zone, connection(), position: {3.0, 0.0, 0.0}, character: [level: 50])
      {:ok, zone: zone, player: player, boss: stand(zone, @slimy, {0.0, 0.0, 0.0})}
    end

    test "the lift ends: the state goes for good", %{zone: zone, player: player, boss: boss} do
      health(zone, player, 100_000_000)
      Instance.scripts(zone, {:signal_maps, :cast, {boss, @lift, player}})
      await_packet(:server_entity_cc_state_set, 5_000)
      # its own 15 s
      data = await_packet(:server_entity_cc_state_remove, 20_000)
      assert last_bit(data) == 0
      assert script_errors(zone) == []
    end

    test "death in the lift ends it", %{zone: zone, player: player, boss: boss} do
      health(zone, player, 100_000_000)
      Instance.scripts(zone, {:signal_maps, :cast, {boss, @lift, player}})
      await_packet(:server_entity_cc_state_set, 5_000)
      health(zone, player, 1)
      data = await_packet(:server_entity_cc_state_remove, 5_000)
      assert last_bit(data) == 0
      assert held(zone, player) == []
      assert script_errors(zone) == []
    end

    test "of two holds at once the first ends alone", %{zone: zone, player: player, boss: boss} do
      health(zone, player, 100_000_000)
      Instance.scripts(zone, {:signal_maps, :cast, {boss, @lift, player}})
      state_packet(:server_entity_cc_state_set, player, 5_000)
      Instance.scripts(zone, {:signal_maps, :cast, {boss, @surge, player}})
      state_packet(:server_entity_cc_state_set, player, 5_000)

      assert [%{effect_unique_id: lift}] =
               for(a <- held(zone, player), a.spell4_id == @lift, do: a)

      assert [%{effect_unique_id: surge}] =
               for(a <- held(zone, player), a.spell4_id == @surge, do: a)

      # the Surge's 2 s are over, the lift's 15 s are not
      data = state_packet(:server_entity_cc_state_remove, player, 5_000)
      assert {effect_of(data), last_bit(data)} == {surge, 0}
      assert [%{effect_unique_id: ^lift}] = held(zone, player)

      refute Enum.any?(
               collect_packets_for(2_000),
               &match?({:server_entity_cc_state_remove, <<^player::little-32, _::binary>>}, &1)
             )

      data = state_packet(:server_entity_cc_state_remove, player, 20_000)
      assert {effect_of(data), last_bit(data)} == {lift, 0}
      assert held(zone, player) == []
    end

    for {spell, state, ms} <- @own do
      test "#{spell}, of a player's own ability, lasts its #{ms} ms", %{zone: zone} do
        {spell, state, ms} = {unquote(spell), unquote(state), unquote(ms)}
        poacher = stand(zone, @poacher, {30.0, 0.0, 0.0})

        Instance.scripts(zone, {:signal_maps, :cast, {poacher, spell, poacher}})
        assert_lasts(poacher, state, ms)
        assert script_errors(zone) == []
      end
    end
  end

  # -- helpers ----------------------------------------------------------------------

  defp stand(zone, creature, at) do
    Instance.scripts(zone, {:signal_maps, :spawn, {creature, at}})

    eventually(
      fn ->
        case creatures_of(zone, creature, at, 5.0) do
          [c | _] -> c.entity.guid
          _ -> nil
        end
      end,
      5_000
    )
  end

  # The next packet of this kind about `unit`.
  defp state_packet(op, unit, timeout) do
    case await_packet(op, timeout) do
      <<^unit::little-32, _::binary>> = data -> data
      _other -> state_packet(op, unit, timeout)
    end
  end

  # The state comes and goes after its time. The time runs from the cast's own moment and the state is told at the next
  # look, so between the two packets it can be up to one look shorter; it ends at most two looks late.
  defp assert_lasts(unit, state, ms) do
    set = state_packet(:server_entity_cc_state_set, unit, 5_000)
    from = System.monotonic_time(:millisecond)
    gone = state_packet(:server_entity_cc_state_remove, unit, ms + 3_000)
    lasted = System.monotonic_time(:millisecond) - from

    assert {state_of(set), state_of(gone), last_bit(gone)} == {state, state, 0}
    assert lasted in (ms - @look_ms)..(ms + 2 * @look_ms + 100), "#{lasted} ms"
  end

  defp state_of(data), do: :binary.decode_unsigned(data, :little) >>> 32 &&& 0x1F
  defp effect_of(data), do: :binary.decode_unsigned(data, :little) >>> 69 &&& 0xFFFFFFFF

  defp health(zone, player, health),
    do:
      :ok = Instance.update_entity(zone, player, &%{&1 | health: health, max_health: 100_000_000})

  defp held(zone, player),
    do: for(a <- Instance.spell_state(zone, player)[:auras] || [], a[:cc_state] != nil, do: a)

  defp rows(spell), do: BezgelorData.Store.get_spell4_effects(spell)

  # The auras `row` puts on a hostile player when a creature casts its spell.
  defp land(row) do
    player = %{
      guid: @me,
      type: :player,
      entity_type: 20,
      health: 100,
      faction: 167,
      level: 50,
      alive?: true,
      position: {3.0, 0.0, 0.0},
      auras: []
    }

    boss = %{
      guid: @boss,
      type: :creature,
      entity_type: 0,
      health: 100,
      creature_id: @slimy,
      faction: 691,
      level: 50,
      alive?: true,
      position: {0.0, 0.0, 0.0}
    }

    t = %{flags: 2, unit: player, effects: []}

    {_, actions, _} =
      AuraEffects.apply(row, row.id, t, 0, %{id: row.spellId}, boss, {[t], [], []})

    for {:apply_aura, @me, aura} <- actions, is_integer(aura[:cc_state]) do
      {_auras, _events} = Auras.add(%{}, aura, 0)
      aura
    end
  end

  defp removed_bit(aura) do
    {:server_entity_cc_state_remove, data} = AuraPackets.cc_remove(@me, aura)
    last_bit(data)
  end

  # ServerEntityCCStateRemove: unit 32, state 5, cast 32, effect 32, then the bit.
  defp last_bit(data), do: :binary.decode_unsigned(data, :little) >>> 101 &&& 1
end
