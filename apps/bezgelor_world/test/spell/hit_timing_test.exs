defmodule BezgelorWorld.Spell.HitTimingTest do
  @moduledoc """
  Hits the client times by the caster's animation (`BezgelorWorld.Spell.HitTiming`), with the
  client's own tables and the models' event times (ModelEvents.json): a creature's swing lands at
  its model's Hit (a yeti's Default_Attack_L2R 533 ms in, a garr's 667 ms; owner report 57), a
  player's melee ability at the Hit of the player's model, a missile that waits for an animation
  event waits for it too, and a caster without a model hits at the Go. ServerSpellGo goes out at
  the Go in every case; the combat log and the health come with the hit.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.{Caster, HitTiming, Missile, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5

  # [AUTO-ATTACK] Yeti - Auto-Attack #1 (Spell4 33251) and Garr/Ash Hen (6275): primary caster
  # VisualEffect 1372, ModelSequence 1515 Default_Attack_L2R.
  @yeti_attack 33251
  @garr_attack 6275
  # Creature2DisplayInfo 22384 (Yeti.M3, the Northern Wilds yetis) and 21424 (Garr.m3, report 57's
  # Muddybrook Razortooth Garr, Creature2 61455).
  @yeti_display 22384
  @garr_display 21424
  # Kick (Warrior, 38017): 2H_Cast_Action_05 (910); its row waits 166 ms (delayTime) for the Go.
  @kick 38017
  # Atomize (Medic, Spell4Base 25692, tier 1 Spell4 41496): rows flagged 0x1; its missile (8029)
  # waits for the Hit (event 2).
  @atomize 25692

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, distance)

  defp player(class, attrs \\ %{}) do
    Map.merge(
      %{
        guid: 0x2000_0001,
        type: :player,
        entity_type: 20,
        position: @pos,
        rotation: {@yaw, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 166,
        level: 6,
        health: 600,
        max_health: 600,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(class, 6) |> Map.put(36, 100.0) |> Map.put(35, 100.0),
        alive?: true,
        class: class,
        race: 1,
        sex: 0,
        vitals: %{},
        abilities: [],
        action_set: [],
        auras: []
      },
      attrs
    )
  end

  defp creature(n, position, attrs) do
    Map.merge(
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 6,
        health: 5_000,
        max_health: 5_000,
        shield: 0,
        max_shield: 0,
        properties: %{35 => 100.0},
        alive?: true,
        vitals: %{}
      },
      attrs
    )
  end

  # A creature 2 m ahead of the player, facing it, of Creature2Difficulty 1 (the auto-attacks'
  # damage rows are gated on the caster's difficulty, Prerequisite type 179).
  defp attacker(attrs) do
    at = ahead(2.0)

    creature(
      1,
      at,
      Map.merge(
        %{rotation: {Telegraph.angle_to(at, @pos), 0.0, 0.0}, creature_difficulty: 1},
        attrs
      )
    )
  end

  defp world(units) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # Cast and run the first execution at its scheduled time: {execution time, actions}.
  defp go(request, unit, units) do
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    [{delay, id}] = for {:schedule, delay, id} <- actions, do: {delay, id}
    {_caster, actions} = Caster.execute(caster, id, unit, delay, world(units))
    {delay, actions}
  end

  defp impacts(actions),
    do: for({:impact, ms, target, landed, _blocked} <- actions, do: {ms, target, landed})

  defp check_packets(actions) do
    for {_, opcode, payload} <- actions,
        is_binary(payload),
        ClientOracle.available?(),
        do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, payload)})
  end

  describe "a creature's swing" do
    test "lands at its model's Hit: the yeti's 533 ms into Default_Attack_L2R" do
      victim = player(4)
      yeti = attacker(%{display_info: @yeti_display})

      {at, actions} = go(%{spell4_id: @yeti_attack, target_id: victim.guid}, yeti, [victim])

      assert at == 0
      assert Enum.any?(actions, &match?({:to_all, :server_spell_go, _}, &1))
      # Nothing lands at the Go: no damage, no combat log.
      assert for({:damage, _, _, _} <- actions, do: 1) == []
      refute Enum.any?(actions, &match?({:to_all, :server_combat_log, _}, &1))

      assert [{533, guid, landed} | _] = impacts(actions)
      assert guid == victim.guid
      assert [{:damage, ^guid, amount, _} | _] = for({:damage, _, _, _} = d <- landed, do: d)
      assert amount > 0
      # The Go's result is the client's log line (it holds the number back itself): none at the hit.
      refute Enum.any?(landed, &match?({:to_all, :server_combat_log, _}, &1))
      # The cast's ServerSpellFinish waits for the blow.
      assert {:schedule_finish, 533, _} = List.keyfind(actions, :schedule_finish, 0)

      check_packets(actions)
      check_packets(landed)
    end

    test "each model has its own Hit: the garr's comes 667 ms in (report 57)" do
      garr = %{type: :creature, display_info: @garr_display}
      assert HitTiming.animation_ms(%{id: @garr_attack}, garr) == 667

      assert HitTiming.animation_ms(%{id: @yeti_attack}, %{garr | display_info: @yeti_display}) ==
               533
    end

    test "a creature whose model has no Hit for the spell, or no known model, hits at the Go" do
      victim = player(4)

      for display <- [0, nil] do
        unit = attacker(%{display_info: display})
        {_at, actions} = go(%{spell4_id: @yeti_attack, target_id: victim.guid}, unit, [victim])
        assert impacts(actions) == []
        assert [{:damage, _, _, _} | _] = for({:damage, _, _, _} = d <- actions, do: d)
      end
    end
  end

  describe "a player's ability" do
    test "a melee row lands at the Hit of the player's model (Kick: Go at once, 166 ms delay, then 167 ms)" do
      target = creature(1, ahead(3.0), %{})

      {at, actions} = go(%{spell4_base_id: @kick, target_id: target.guid}, player(1), [target])

      # The Go goes out at the press (the swing's trail and sound play with the animation); the
      # hit lands after Kick's 166 ms delayTime and then the model's 167 ms to its Hit, as when the
      # Go waited the 166 ms.
      assert at == 0
      assert [{333, guid, landed}] = impacts(actions)
      assert guid == target.guid
      assert [{:damage, ^guid, amount, _}] = for({:damage, _, _, _} = d <- landed, do: d)
      assert amount > 0
      check_packets(actions)
      check_packets(landed)
    end

    test "the model is the race's, male or female; no race, no delay" do
      kick = %{id: 58591}
      assert HitTiming.animation_ms(kick, player(1)) == 167
      assert HitTiming.animation_ms(kick, player(1, %{sex: 1})) == 166
      assert HitTiming.animation_ms(kick, player(1, %{race: nil})) == 0
      assert HitTiming.caster_model(player(1)) == {Store.race_model(1, 0), 2}
    end

    test "a missile that waits for the Hit (Atomize) lands after its flight and the Hit" do
      target = creature(1, ahead(10.0), %{})
      spell4 = Store.get_spell4_for_tier(@atomize, 1) |> elem(1)
      missile = Store.spell4_timing_missile(spell4.id)
      assert missile.modelEventIdDelayedBy == 2

      medic = player(4, %{auras: [54_913]})
      {_at, actions} = go(%{spell4_base_id: @atomize, target_id: target.guid}, medic, [target])

      flight = Missile.impact_ms(missile, @pos, target.position)
      assert [{ms, _, _} | _] = impacts(actions)
      assert ms == flight + 300
    end
  end

  describe "the client's rule (0x1405d77a0)" do
    test "only the timed types, not periodic; flags 0x1 rows by their missile" do
      unit = %{type: :creature, display_info: @yeti_display}
      spell4 = %{id: @yeti_attack}
      row = %{effectType: 8, flags: 0x80}

      assert %{missile: nil, animation_ms: 533} = HitTiming.timing(row, spell4, unit)
      assert HitTiming.timing(%{row | effectType: 26}, spell4, unit) == nil
      assert HitTiming.timing(Map.put(row, :tickTime, 500), spell4, unit) == nil
      # A missile row of a spell without a missile shows at once (no animation part either).
      assert HitTiming.timing(%{row | flags: 0x1}, spell4, unit) == nil
      assert HitTiming.impact_ms(%{missile: nil, animation_ms: 533}, @pos, ahead(5.0)) == 533
    end

    test "the weapon swaps the sequence (ModelSequenceByWeapon)" do
      # Spell4 63695 plays 1665, whose ByWeapon row swaps it to 1717 (1H), 1668 (2H), ...,
      # 6711 (heavy gun); a sequence without a row, or a weapon without a swap, stays.
      assert Store.spell_sequence(63695) == 1665
      assert Store.spell_sequence(63695, 1) == 1717
      assert Store.spell_sequence(63695, 2) == 1668
      assert Store.spell_sequence(63695, 9) == 1665
      assert Store.spell_sequence(63695, 10) == 6711
      assert Store.spell_sequence(@yeti_attack, 2) == 1515
      assert Store.spell_sequence(-1) == nil
    end
  end

  # GitHub #3901. The rocket of "Light the Sky" (Spell4 32565): its client missiles have no speed, the spell has 90 m/s.
  describe "a missile whose flight the server tells the client" do
    @rocket 32_565

    test "is read from the tables: 90 m/s for the rocket, none for a missile with a speed of its own or no missile" do
      assert Missile.served_speed(@rocket) == 90
      for spell <- [41_496, @kick, @yeti_attack, 0], do: assert(Missile.served_speed(spell) == nil)
    end

    test "from the bar of the vehicle its pilot sits in: the Go has the flight, the hit waits for it, no ground stops it" do
      target = creature(1, ahead(180.0), %{})
      pilot = player(1, %{shown_as: {0x4000_0009, [@rocket]}})
      {0, actions} = go(%{spell4_id: @rocket, target_id: target.guid}, pilot, [target])

      assert [%{missiles: [flight]}] = gos(actions)
      assert %{target_id: target_id, travel_ms: ms} = flight
      assert target_id == target.guid
      assert_in_delta ms, 2_000, 2
      assert [{:impact, at, ^target_id, _landed, nil}] = for({:impact, _, _, _, _} = i <- actions, do: i)
      assert_in_delta at, ms, 2
      check_packets(actions)
    end

    test "nobody else's Go has a flight, and every other missile still needs its line of sight as it lands" do
      target = creature(1, ahead(20.0), %{})

      for shown_as <- [nil, {0x4000_0009, [@kick]}] do
        {0, actions} = go(%{spell4_id: @rocket, target_id: target.guid}, player(1, %{shown_as: shown_as}), [target])
        assert [%{missiles: []}] = gos(actions)
        assert impacts(actions) == []
      end

      # (a bolt at one target, Spell4 23081, also from a vehicle's bar: its missile has a speed of its own)
      for shown_as <- [nil, {0x4000_0009, [23_081]}] do
        {_at, actions} = go(%{spell4_id: 23_081, target_id: target.guid, user_initiated: false}, player(4, %{shown_as: shown_as}), [target])
        assert Enum.all?(gos(actions), &(&1.missiles == []))
        assert [_ | _] = blocked = for({:impact, _, _, _, blocked} <- actions, do: blocked)
        assert Enum.all?(blocked, &is_list/1)
      end
    end

    defp gos(actions), do: for({_, :server_spell_go, data} <- actions, do: Decode.go(data))

    test "is timed only for the vehicle its pilot sits in" do
      {:ok, rocket} = Store.get(:spells, @rocket)
      row = Enum.find(Store.get_spell4_effects(@rocket), &(&1.effectType == 8))
      pilot = %{type: :player, guid: 1, shown_as: {2, [@rocket]}}
      far = {0.0, 0.0, 180.0}

      assert HitTiming.impact_ms(HitTiming.timing(row, rocket, pilot), {0.0, 0.0, 0.0}, far) == 2_000

      for unit <- [%{pilot | shown_as: nil}, %{pilot | shown_as: {2, [@kick]}}, Map.delete(pilot, :shown_as)],
          do: assert(HitTiming.impact_ms(HitTiming.timing(row, rocket, unit), {0.0, 0.0, 0.0}, far) == 0)
    end
  end
end
