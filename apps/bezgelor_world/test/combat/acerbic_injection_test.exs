defmodule BezgelorWorld.Combat.AcerbicInjectionTest do
  @moduledoc """
  The Medic's Acerbic Injection (AMP 767, augment 59034): "When dropping below 30% health you become
  Rooted and restore ... health every 1s for 2s. Can only occur every 120s. Root: Prevents movement."
  (text 532905). Its proc casts 60841 on the Medic: a heal over time (147519), the Root (147526, CCState 2
  for 2 s, `targetFlags` 1) and a proxy of the cooldown 62569. The Root was dropped, as every other
  crowd-control row a player's own ability aims at its caster is.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @amp 767
  @heal 60_841
  @root_row 147_526
  @cooldown 62_569
  @root 2
  @pos {1000.0, 10.0, 1000.0}

  describe "in a zone" do
    setup do
      packet_log()
      {zone, world_id} = start_zone()
      medic = enter_player(zone, 431, class: 4, level: 50, position: @pos, health: 10_000)
      attacker = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 1_000_000, level: 50)
      {:ok, %{spell4IdAugment: augment}} = Amps.get(@amp)
      send(server(zone), {:spec_auras, medic, [], [augment]})

      eventually(fn ->
        Enum.any?(auras(zone, medic), &(&1.spell4_id == augment and is_map(&1[:proc])))
      end)

      {:ok, zone: zone, medic: medic, attacker: attacker}
    end

    test "dropping below 30% health Roots the Medic for 2 s, heals it and starts the cooldown",
         ctx do
      %{zone: zone, medic: medic} = ctx
      threshold = div(player(zone, medic).max_health * 30, 100)

      # Above 30%: nothing.
      set_player_health(zone, medic, threshold + 50)
      flush_sent()
      hit(ctx, 1)
      sent = collect(300, 431)
      assert own(zone, medic, @heal) == []
      assert own(zone, medic, @cooldown) == []
      refute List.keymember?(sent, :server_entity_cc_state_set, 0)

      # Below it: the heal, the cooldown and the Root.
      set_player_health(zone, medic, threshold + 1)
      hit(ctx, 10)
      eventually(fn -> own(zone, medic, @cooldown) != [] end)

      assert [%{duration: 120_000}] = own(zone, medic, @cooldown)

      assert Enum.any?(own(zone, medic, @heal), &(&1.effect_id == 147_519)),
             "the heal over time is not on"

      assert [%{cc_state: @root, duration: 2_000, caster_guid: ^medic}] = roots(zone, medic),
             "Acerbic Injection did not Root the Medic"

      # Shown to the client, and gone after its 2 s; the heal has landed and the cooldown stays.
      sent = collect(3_000, 431)

      assert Enum.any?(
               sent,
               &match?({:server_entity_cc_state_set, <<^medic::little-32, _::binary>>}, &1)
             )

      assert Enum.any?(
               sent,
               &match?({:server_entity_cc_state_remove, <<^medic::little-32, _::binary>>}, &1)
             )

      assert roots(zone, medic) == []
      assert player(zone, medic).health > threshold + 1
      assert [_] = own(zone, medic, @cooldown)

      # Dropping below 30% again inside the 120 s does nothing.
      set_player_health(zone, medic, threshold + 1)
      flush_sent()
      hit(ctx, 10)
      sent = collect(500, 431)
      assert own(zone, medic, @heal) == []
      refute List.keymember?(sent, :server_entity_cc_state_set, 0)
      assert_consistent(zone, lenient_combat: true)
    end
  end

  describe "the crowd-control row" do
    test "lands on the Medic who casts it, not shortened by the Medic's own CC resilience" do
      # Property 165, the CC Duration Modifier: half of a foe's crowd control is left.
      medic = unit(1, :player, %{165 => 0.5})

      assert {[@root_row], [%{cc_state: @root, duration: 2_000}]} =
               run(@heal, @root_row, medic, medic)
    end

    test "does not land on another friendly player" do
      assert {[], []} = run(@heal, @root_row, unit(2, :player), unit(1, :player))
    end

    test "another spell's Root of the same shape, on its player caster, stays out" do
      for {spell4_id, row_id} <- [{57_234, 136_468}, {66_407, 166_771}] do
        assert %{targetFlags: 1, dataBits00: @root} = row(spell4_id, row_id)
        medic = unit(1, :player)
        assert {[], []} = run(spell4_id, row_id, medic, medic)
      end
    end

    test "only this row of the spell: another state or row id on the caster stays out" do
      medic = unit(1, :player)
      row = row(@heal, @root_row)
      assert {[], []} = run_row(%{row | dataBits00: 0}, @heal, medic, medic)
      assert {[], []} = run_row(%{row | id: 1}, @heal, medic, medic)
    end

    test "a hostile Root lands on a foe and not on the player who casts it" do
      row = %{row(@heal, @root_row) | id: 1, targetFlags: 2}
      caster = unit(1, :player)
      foe = Map.put(unit(3, :creature), :faction, 171)
      assert {[1], [%{cc_state: @root}]} = run_row(row, 1, foe, caster)
      assert {[], []} = run_row(row, 1, caster, caster)
    end
  end

  defp server({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp auras(zone, guid),
    do: Map.values(Map.get(zone_state(zone).player_info[guid], :auras) || %{})

  defp own(zone, guid, spell4_id),
    do: Enum.filter(auras(zone, guid), &(&1.spell4_id == spell4_id))

  defp roots(zone, guid), do: Enum.filter(auras(zone, guid), &(&1[:cc_state] == @root))

  # A settled creature hit of `amount`: no roll or mitigation moves it off the threshold.
  defp hit(%{zone: zone, medic: medic, attacker: attacker}, amount),
    do:
      send(
        server(zone),
        {:creature_spell_impact, attacker, medic, [{:damage, medic, amount, nil}], nil}
      )

  defp unit(guid, type, properties \\ %{}) do
    %{
      guid: guid,
      type: type,
      entity_type: if(type == :player, do: 20, else: 0),
      faction: 166,
      level: 50,
      health: 1_000,
      max_health: 10_000,
      alive?: true,
      class: 4,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      properties: properties,
      auras: []
    }
  end

  defp row(spell4_id, row_id),
    do: Enum.find(Store.get_spell4_effects(spell4_id), &(&1.id == row_id))

  defp run(spell4_id, row_id, target, caster),
    do: run_row(row(spell4_id, row_id), spell4_id, target, caster)

  # `{listed effect ids, auras}` of one row on `target`.
  defp run_row(row, spell4_id, target, caster) do
    t = %{flags: 1, unit: target, effects: []}
    {[t], actions, _} = AuraEffects.apply(row, 9, t, 0, %{id: spell4_id}, caster, {[t], [], []})
    {Enum.map(t.effects, & &1.entry.id), for({:apply_aura, _, aura} <- actions, do: aura)}
  end
end
