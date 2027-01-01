defmodule BezgelorWorld.Zone.SpecHooksTest do
  @moduledoc """
  A player's action sets in a zone instance (Zone.SpecHooks): ability tiers
  choosing the Spell4 that is cast, AMPs as lasting auras that change what the
  character is, switching sets and stances, respec prices, level-ups and
  spell-effect grants. The client's messages are fed in as the handlers do.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Abilities
  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorProtocol.Handler.CastSpellHandler
  alias BezgelorProtocol.Packets.World.{ClientCommitAmpSpec, ClientNonSpellActionSetChanges}
  alias BezgelorProtocol.Packets.World.{ClientRequestActionSetChanges, ClientRespecAmps}
  alias BezgelorWorld.Ability.{Loadout, Persistence, Wallet}
  alias BezgelorWorld.AmpWire
  alias BezgelorWorld.Spell.PropertyModifiers
  alias BezgelorWorld.TestHelpers
  alias BezgelorWorld.Zone.{Duels, Instance, InstanceSupervisor, PlayerResources}

  # Warrior abilities: Emergency Reserves (self cast, 9 tiers), Relentless Strikes, Kick
  @reserves 18585
  @relentless 18309
  @guid EntityId.player(9_001)
  @id 9_001
  @pos {1000.0, 10.0, 1000.0}
  # Critical Hit I (AMP 23): Spell4 56845, a UnitPropertyModifier until removed
  @crit_amp 23
  @crit_spell 56845

  setup do
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    Persistence.reset(@id)
    Wallet.set_memory(@id, 0)
    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :innate_passives, false)
      InstanceSupervisor.stop_instance(world_id, 1)
      Persistence.reset(@id)
    end)

    {:ok, zone: {world_id, 1}, pid: pid}
  end

  # A fake connection reporting packets and ability-slot updates in arrival order.
  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})

          {:ability_slots_changed, entry_ref, slots, packets} ->
            if is_reference(entry_ref), do: send(test, {:map_entry_packets, entry_ref, packets})
            if slots, do: send(test, {:sent, :ability_slots_changed, slots})
            for {opcode, data} <- packets, do: send(test, {:sent, opcode, data})

          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, level \\ 15, class \\ 1, map_entry_ref \\ nil) do
    conn = connection()

    player = %Entity{
      guid: @guid,
      type: :player,
      name: "Spec",
      level: level,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 1000,
      max_health: 1000
    }

    character = %{
      id: @id,
      name: "Spec",
      race: 1,
      sex: 0,
      class: class,
      level: level,
      faction_id: 167
    }
    :ok = Instance.enter(zone, player, character, conn, %{}, map_entry_ref)
    conn
  end

  defp info(pid), do: Map.put_new(:sys.get_state(pid).player_info[@guid], :auras, %{})

  defp request(zone, actions, opts \\ []) do
    Instance.spec_request(
      zone,
      @guid,
      {:changes,
       %ClientRequestActionSetChanges{
         actions: actions,
         action_set_index: Keyword.get(opts, :spec, 0),
         action_tiers: Keyword.get(opts, :tiers, []),
         amps: Keyword.get(opts, :amps, [])
       }}
    )
  end

  defp flush(pid), do: :sys.get_state(pid)

  # Puts the player in an active duel. Every creature tick (250 ms) works out again who is in combat, so a guid only
  # put in `players_in_combat` is out of combat again at the next tick.
  defp fight(pid) do
    opponent = @guid + 1

    duel = %{
      id: 1,
      challenger: @guid,
      opponent: opponent,
      names: %{@guid => "Spec", opponent => "Opponent"},
      character_ids: %{@guid => @id, opponent => @id + 1},
      faction: 167,
      phase: :active,
      requested_at: 0,
      accepted_at: 0,
      started_at: 0,
      center: @pos,
      flag: nil,
      outside: MapSet.new(),
      timers: %{}
    }

    :sys.replace_state(pid, fn st ->
      duels = %{Duels.new() | duels: %{1 => duel}, by_player: %{@guid => 1, opponent => 1}, next_id: 2}

      st
      |> Map.put(:duels, duels)
      |> Map.put(:players_in_combat, MapSet.put(st.players_in_combat, @guid))
    end)
  end

  # Let the zone finish what a request set going (the casts of spells run on timers).
  defp settle(pid) do
    flush(pid)
    Process.sleep(60)
    flush(pid)
  end

  defp aura_spells(pid), do: info(pid).auras |> Map.values() |> Enum.map(& &1.spell4_id)

  # Packets received so far, oldest first.
  defp sent(ms \\ 50) do
    receive do
      {:sent, opcode, data} -> [{opcode, data} | sent(ms)]
    after
      ms -> []
    end
  end

  defp opcodes(packets), do: Enum.map(packets, &elem(&1, 0))

  defp spell_start_id(data) do
    <<_unique::binary-4, a, b, c, _::binary>> = data
    a + b * 256 + Bitwise.band(c, 3) * 65_536
  end

  # A passive shield can also start while the requested cast is being processed.
  defp reserves_casts do
    ranks = for tier <- 1..Abilities.max_tier(@reserves), do: Abilities.tier_spell4(@reserves, tier)
    for {:server_spell_start, data} <- sent(), id = spell_start_id(data), id in ranks, do: id
  end

  describe "ability tiers" do
    test "a tier 3 ability casts its tier 3 Spell4; tier 1 casts the base one", %{zone: zone, pid: pid} do
      _conn = enter(zone)
      request(zone, [@reserves])
      flush(pid)
      _ = sent()

      Instance.cast_spell(zone, @guid, %{spell4_base_id: @reserves, tier: 1, target_id: 0})
      flush(pid)
      assert [id] = reserves_casts()
      assert id == Abilities.tier_spell4(@reserves, 1)
      assert id == 32358

      request(zone, [@reserves], tiers: [{@reserves, 3}])
      flush(pid)
      packets = sent()
      assert :server_spell_update in opcodes(packets)
      assert :server_ability_points in opcodes(packets)
      assert info(pid).spec.sets[0].tiers == %{@reserves => 3}

      # the cooldown of the first cast would refuse a second; use a fresh zone state
      :sys.replace_state(pid, fn st ->
        update_in(st.player_info[@guid].caster, fn _ -> BezgelorWorld.Spell.Caster.new() end)
      end)

      Instance.cast_spell(zone, @guid, %{spell4_base_id: @reserves, tier: 1, target_id: 0})
      flush(pid)
      assert [id] = reserves_casts()
      assert id == Abilities.tier_spell4(@reserves, 3)
      assert id != 32358
    end

    test "tiers are limited by points: level 15 has 6, tier index 5 needs level 25", %{zone: zone, pid: pid} do
      enter(zone)
      request(zone, [@reserves], tiers: [{@reserves, 5}])
      flush(pid)
      packets = sent()
      # refused: the client is told the saved set again with the error result
      assert [{:server_action_set, data} | _] = Enum.filter(packets, &(elem(&1, 0) == :server_action_set))
      assert {0, 1, 0x0E} = action_set_fields(data)
      assert info(pid).spec.sets[0].tiers == %{}
    end
  end

  describe "AMPs" do
    test "an AMP aura is applied and alters the character's property; unallocating removes it", %{zone: zone, pid: pid} do
      Wallet.set_memory(@id, 1_000_000)
      enter(zone)
      request(zone, [@reserves], amps: [@crit_amp])
      settle(pid)

      info = info(pid)
      assert info.spec.sets[0].amps == [@crit_amp]
      assert info.spells.amps == [@crit_spell]
      aura = info.auras |> Map.values() |> Enum.find(&(&1.spell4_id == @crit_spell))
      assert aura, "the AMP's augment spell is not on the player: #{inspect(Map.keys(info.auras))}"
      assert %{property: property} = aura.modifier

      base = info.properties[property] || BezgelorData.Store.unit_property_default(property)

      modified =
        PropertyModifiers.apply(
          info.properties,
          Map.values(info.auras),
          15,
          &BezgelorData.Store.unit_property_default/1
        )

      assert modified[property] != base

      # respec it out: the aura goes and the price is charged
      Instance.spec_request(zone, @guid, {:respec, %ClientRespecAmps{spec_index: 0, respec_type: 2, value: @crit_amp}})
      settle(pid)
      info = info(pid)
      assert info.spec.sets[0].amps == []
      refute Enum.any?(Map.values(info.auras), &(&1.spell4_id == @crit_spell))
      assert info.spells.amps == []
      # 137 (level 15 factor) * 1.1 * 1 power
      assert Wallet.credits(@id) == 1_000_000 - trunc(137 * 1.1 * 1)
    end

    test "a respec the character can't pay changes nothing", %{zone: zone, pid: pid} do
      enter(zone)
      request(zone, [], amps: [@crit_amp])
      flush(pid)
      _ = sent()

      Instance.spec_request(zone, @guid, {:respec, %ClientRespecAmps{spec_index: 0, respec_type: 0, value: 0}})
      flush(pid)
      packets = sent()
      assert info(pid).spec.sets[0].amps == [@crit_amp]
      assert :server_generic_error in opcodes(packets)
      assert :server_amp_respec_result not in opcodes(packets)
    end

    test "AMPs saved earlier are on the player when it enters", %{zone: zone, pid: pid} do
      character = %{id: @id, name: "Spec", race: 1, sex: 0, class: 1, level: 15}
      state = Persistence.load(character)
      set = %{Loadout.set(state, 0) | amps: [@crit_amp]}
      :ok = Persistence.save(@id, put_in(state.sets[0], set))

      enter(zone)
      settle(pid)
      assert @crit_spell in aura_spells(pid)
    end

    test "a commit with fewer AMPs respecs the rest out for the Full price on the power removed", %{zone: zone, pid: pid} do
      Wallet.set_memory(@id, 10_000)
      enter(zone)
      request(zone, [], amps: [@crit_amp])
      flush(pid)
      _ = sent()

      Instance.spec_request(zone, @guid, {:commit_amps, %ClientCommitAmpSpec{amps: []}})
      settle(pid)
      assert info(pid).spec.sets[0].amps == []
      assert Wallet.credits(@id) == 10_000 - 137
    end
  end

  describe "AMP abilities in play" do
    # Tremor (Spell4Base 21806, Spell4 36227): a Warrior ability at level 16, gated by AMP 40.
    # Set 1 is saved with that AMP (a commit would need a chain of AMPs for its category tiers);
    # switching the active set is the in-play change of the active AMPs.
    @tremor_base 21806
    @tremor_amp 40
    @mirage 33_366
    @mirage_base 19_362

    # Assault Power I–III, Power Hitter and Laceration open Tremor on distinct Warrior nodes.
    defp tremor_allocation, do: [35, 36, 37, 30, 38, @tremor_amp]

    defp save_set_with_tremor do
      character = %{id: @id, name: "Spec", race: 1, sex: 0, class: 1, level: 25, faction_id: 167}
      state = Persistence.load(character)

      :ok =
        Persistence.save(
          @id,
          put_in(state.sets[1], %{Loadout.set(state, 1) | amps: [@tremor_amp]})
        )
    end

    test "Mirage is never cast by an AMP commit, switch or re-entry", %{zone: zone, pid: pid} do
      amps = [51, 207, 354, 816, 941]
      state = %{ActionSets.new_state() | bonus_power: 1}
      :ok = Persistence.save(@id, state)
      enter(zone, 15, 3)
      initial_vitals = info(pid).vitals

      Instance.spec_request(zone, @guid, {:commit_amps, %ClientCommitAmpSpec{amps: amps}})
      assert_mirage_idle(pid, false)
      assert info(pid).spec.sets[0].amps == amps
      assert info(pid).vitals == initial_vitals

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      flush(pid)
      assert info(pid).spec.active == 1
      Instance.spec_request(zone, @guid, {:set_spec, 0})
      assert_mirage_idle(pid, false)
      assert info(pid).spec.active == 0
      assert info(pid).vitals == initial_vitals

      Instance.leave(zone, @guid)
      enter(zone, 15, 3)
      assert info(pid).spec.sets[0].amps == amps
      assert_mirage_idle(pid, false)
      assert info(pid).vitals == initial_vitals

      Instance.leave(zone, @guid)
      enter(zone, 16, 3)
      assert_mirage_idle(pid, true)

      Instance.cast_spell(zone, @guid, %{spell4_base_id: @mirage_base, target_id: @guid})
      TestHelpers.wait_until(fn ->
        Enum.any?(BezgelorWorld.Zone.Traps.traps(flush(pid)), fn {_guid, trap} ->
          trap.source_spell4_id == @mirage
        end)
      end)
      assert @mirage in for({:server_spell_start, data} <- sent(), do: spell_start_id(data))
    end

    defp assert_mirage_idle(pid, known?) do
      settle(pid)
      state = flush(pid)
      player = state.player_info[@guid]
      known = @mirage_base in AbilityPackets.present(player.spells.abilities)
      assert known == known?
      refute Map.has_key?(player.caster.cooldowns, @mirage)
      refute @mirage in aura_spells(pid)
      assert BezgelorWorld.Zone.Traps.traps(state) == %{}
      refute @mirage in for({:server_spell_start, data} <- sent(), do: spell_start_id(data))
    end

    test "switching to the set with the AMP puts the ability in the book; switching away takes it out",
         %{zone: zone, pid: pid} do
      save_set_with_tremor()
      enter(zone, 25)
      settle(pid)
      known = info(pid).spells.abilities
      refute @tremor_base in known

      # Leave only the last learned slot available to exercise the reserved-slot boundary.
      slot = AbilityPackets.mount_slot_base() - 1
      slots_before = known ++ Enum.take(200_000..200_255, slot - length(known))
      :sys.replace_state(pid, &put_in(&1.player_info[@guid].spells.abilities, slots_before))
      granted_slots = slots_before ++ [@tremor_base]
      empty_slots = slots_before ++ [{:vacant, @tremor_base}]
      _ = sent()

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      settle(pid)
      info = info(pid)
      assert info.spells.abilities == granted_slots

      assert CastSpellHandler.ability_at(%{abilities: info.spells.abilities}, slot) == @tremor_base

      added = sent()
      assert :server_item_add in opcodes(added)
      assert :server_ability_book in opcodes(added)

      Instance.spec_request(zone, @guid, {:set_spec, 0})
      settle(pid)
      info = info(pid)
      assert info.spells.abilities == empty_slots

      # the client's Ability slot is empty now: a press from it is ignored
      assert CastSpellHandler.ability_at(%{abilities: info.spells.abilities}, slot) == nil

      # The client keeps ability items apart from its other items: ServerItemDelete would leave
      # the item in its Ability slot and the client would go on casting from that slot, which
      # the server now ignores (the ability looked unusable until a relog). ServerAbilityRemove
      # empties the slot.
      removed = sent()
      refute :server_item_delete in opcodes(removed)
      assert [data] = for({:server_ability_remove, data} <- removed, do: data)
      assert ability_location_fields(BezgelorProtocol.PacketReader.new(data)) == {4, slot}
      # ServerAbilityBook only adds entries: the ability is unlearned in every set (index 4), or
      # the builder would go on offering it and a set saved with it would be refused.
      assert {@tremor_base, 0, 4, false} in for({:server_spell_update, d} <- removed, do: spell_update_fields(d))
      assert :server_ability_book in opcodes(removed)
      assert :server_action_set in opcodes(removed)

      # Switching repeatedly fills the same hole without moving any other spell's slot.
      for _ <- 1..3 do
        Instance.spec_request(zone, @guid, {:set_spec, 1})
        settle(pid)
        regranted_slots = info(pid).spells.abilities

        assert CastSpellHandler.ability_at(%{abilities: regranted_slots}, slot) == @tremor_base

        assert regranted_slots == granted_slots
        assert_tremor_added(sent(), granted_slots, slot)

        Instance.spec_request(zone, @guid, {:set_spec, 0})
        settle(pid)
        assert info(pid).spells.abilities == empty_slots
        assert {:ability_slots_changed, empty_slots} in sent()
      end
    end

    test "switching directly to a different AMP ability leaves casts from the retired slot invalid",
         %{zone: zone, pid: pid} do
      power_link = AbilityPackets.spell4_base(53_599)
      assert is_integer(power_link)
      character = %{id: @id, name: "Spec", race: 1, sex: 0, class: 1, level: 25, faction_id: 167}
      spec = Persistence.load(character)
      spec = put_in(spec.sets[0], %{Loadout.set(spec, 0) | amps: [@tremor_amp]})
      spec = put_in(spec.sets[1], %{Loadout.set(spec, 1) | amps: [98]})
      :ok = Persistence.save(@id, spec)

      enter(zone, 25)
      settle(pid)
      slots = info(pid).spells.abilities
      old_slot = Enum.find_index(slots, &(&1 == @tremor_base))
      assert is_integer(old_slot)
      refute power_link in slots
      _ = sent()

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      settle(pid)
      swapped = info(pid).spells.abilities
      power_link_slot = length(slots)
      assert swapped == List.replace_at(slots, old_slot, {:vacant, @tremor_base}) ++ [power_link]
      assert CastSpellHandler.ability_at(%{abilities: swapped}, old_slot) == nil
      assert CastSpellHandler.ability_at(%{abilities: swapped}, power_link_slot) == power_link

      packets = sent()

      assert [server_ability_remove: removed, server_item_add: added] =
               Enum.filter(packets, fn {opcode, _} -> opcode in [:server_ability_remove, :server_item_add] end)

      assert ability_location_fields(BezgelorProtocol.PacketReader.new(removed)) == {4, old_slot}
      assert ability_item_fields(added) == {power_link, {4, power_link_slot}}

      Instance.spec_request(zone, @guid, {:set_spec, 0})
      settle(pid)
      restored = info(pid).spells.abilities
      assert restored == slots ++ [{:vacant, power_link}]
      assert CastSpellHandler.ability_at(%{abilities: restored}, old_slot) == @tremor_base
      assert CastSpellHandler.ability_at(%{abilities: restored}, power_link_slot) == nil
    end

    test "the builder keeps the ability listed, locked, while the active set's AMPs do not unlock it",
         %{zone: zone, pid: pid} do
      save_set_with_tremor()
      enter(zone, 25)
      settle(pid)
      Instance.spec_request(zone, @guid, {:set_spec, 1})
      settle(pid)
      # granted: the book lists it active (tier 1) in every set
      assert [book] = for({:server_ability_book, d} <- sent(), do: book_tiers(d, @tremor_base))
      assert book == [{0, 1}, {1, 1}, {2, 1}, {3, 1}]

      Instance.spec_request(zone, @guid, {:set_spec, 0})
      settle(pid)
      # taken away: the book that follows lists it at tier 0 (in the book, not active), so the
      # Action Set Builder shows it locked instead of not at all
      assert [book] = for({:server_ability_book, d} <- sent(), do: book_tiers(d, @tremor_base))
      assert book == [{0, 0}, {1, 0}, {2, 0}, {3, 0}]
    end

    test "reaching level 16 lists the AMP abilities in the builder, locked", %{zone: zone, pid: pid} do
      enter(zone, 15)
      settle(pid)
      _ = sent()

      Instance.grant_xp_to(zone, @guid, BezgelorDb.Characters.total_xp_for_level(16), 0)
      settle(pid)
      packets = sent(200)
      # the experience table puts this total a few levels past 16: what counts is crossing it
      assert :sys.get_state(pid).entities[@guid].level >= 16
      assert [book] = for({:server_ability_book, d} <- packets, do: book_tiers(d, @tremor_base))
      assert book == [{0, 0}, {1, 0}, {2, 0}, {3, 0}]
      refute @tremor_base in info(pid).spells.abilities
    end

    # ServerSpellAbilityCharges: the Spell4Base id (18 bits) and the count.
    defp charges(packets) do
      for {:server_spell_ability_charges, data} <- packets do
        r = BezgelorProtocol.PacketReader.new(data)
        {:ok, base, r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
        {:ok, count, _r} = BezgelorProtocol.PacketReader.read_uint32(r)
        {base, count}
      end
    end

    defp save_tremor(tier) do
      character = %{id: @id, name: "Spec", race: 1, sex: 0, class: 1, level: 50, faction_id: 167}
      state = Persistence.load(character)

      set = %{
        Loadout.set(state, 0)
        | amps: [@tremor_amp],
          slots: %{0 => @tremor_base},
          tiers: %{@tremor_base => tier}
      }

      :ok = Persistence.save(@id, put_in(state.sets[0], set))
    end

    # Tremor has a 7.5 s cooldown at tiers 1-4 and two charges from tier 5 (Spell4 49922:
    # abilityChargeCount 2, abilityRechargeTime 7500, no cooldown). The client shows no
    # charge until it is told a count, so a Warrior holding tier 5 could never press it.
    test "an ability that has charges only at the tier held is announced with its charges on entry",
         %{zone: zone, pid: pid} do
      save_tremor(5)
      enter(zone, 50)
      settle(pid)
      assert info(pid).spec.sets[0].tiers == %{@tremor_base => 5}
      assert {@tremor_base, 2} in charges(sent())

      # Two presses use the two charges, each told to the client; a third is refused.
      # Two presses (a global cooldown apart) use the two charges, each told to the client.
      for left <- [1, 0] do
        Instance.cast_spell(zone, @guid, %{spell4_base_id: @tremor_base, target_id: 0})
        settle(pid)
        assert {@tremor_base, left} in charges(sent(1_300))
      end

      # A third is refused: no charge is left until one recharges.
      Instance.cast_spell(zone, @guid, %{spell4_base_id: @tremor_base, target_id: 0, client_cast_id: 9})
      settle(pid)
      packets = sent()
      assert :server_spell_cast_result in opcodes(packets)
      refute :server_spell_start in opcodes(packets)
    end

    test "switching to a charged tier tells the client its charges for the current map entry",
         %{zone: zone, pid: pid} do
      save_tremor(4)
      character = %{id: @id, name: "Spec", race: 1, sex: 0, class: 1, level: 50, faction_id: 167}
      state = Persistence.load(character)
      charged = %{state.sets[0] | tiers: %{@tremor_base => 5}}
      :ok = Persistence.save(@id, put_in(state.sets[1], charged))

      entry_ref = make_ref()
      enter(zone, 50, 1, entry_ref)
      settle(pid)
      assert Enum.filter(charges(sent()), &(elem(&1, 0) == @tremor_base)) == []

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      settle(pid)
      assert info(pid).spec.active == 1
      assert_receive {:map_entry_packets, ^entry_ref, [{:server_spell_ability_charges, _} | _] = packets}, 1_000
      assert {@tremor_base, 2} in charges(packets)
    end

    test "switching between charged ranks reports the same spends under the new cap", %{zone: zone, pid: pid} do
      blade = 28756
      character = %{id: @id, name: "Spec", race: 1, sex: 0, class: 3, level: 50, faction_id: 167}
      spec = Persistence.load(character)
      set = %{spec.sets[0] | slots: %{0 => blade}, tiers: %{blade => 9}}
      spec = put_in(spec.sets[0], set)
      :ok = Persistence.save(@id, put_in(spec.sets[1], %{set | tiers: %{blade => 5}}))

      entry_ref = make_ref()
      enter(zone, 50, 3, entry_ref)
      settle(pid)
      assert {blade, 3} in charges(sent())

      Instance.cast_spell(zone, @guid, %{spell4_base_id: blade, target_id: 0})
      settle(pid)
      assert {blade, 2} in charges(sent(300))

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      settle(pid)
      assert info(pid).spec.active == 1
      assert_receive {:map_entry_packets, ^entry_ref, [{:server_spell_ability_charges, _} | _] = packets}, 1_000
      assert {blade, 1} in charges(packets)
      _ = sent()

      Instance.cast_spell(zone, @guid, %{spell4_base_id: blade, target_id: 0})
      settle(pid)
      assert {blade, 0} in charges(sent(300))

      Instance.cast_spell(zone, @guid, %{spell4_base_id: blade, target_id: 0, client_cast_id: 44})
      settle(pid)
      packets = sent()
      assert :server_spell_cast_result in opcodes(packets)
      refute :server_spell_start in opcodes(packets)
    end

    test "a level 15 character gets no gated ability with the AMP (levels 1-15 unchanged)", %{
      zone: zone,
      pid: pid
    } do
      save_set_with_tremor()
      enter(zone, 15)
      settle(pid)
      Instance.spec_request(zone, @guid, {:set_spec, 1})
      settle(pid)
      refute @tremor_base in info(pid).spells.abilities
    end

    test "the set with the AMP keeps the ability on its bar, at its tier, while another set is active",
         %{zone: zone, pid: pid} do
      # Set 1 holds the AMP and Tremor at tier 2 in its first slot; set 0 (active) has neither.
      character = %{id: @id, name: "Spec", race: 1, sex: 0, class: 1, level: 25, faction_id: 167}
      state = Persistence.load(character)
      set1 = %{Loadout.set(state, 1) | amps: [@tremor_amp], slots: %{0 => @tremor_base}, tiers: %{@tremor_base => 2}}
      :ok = Persistence.save(@id, put_in(state.sets[1], set1))

      # Entering with set 0 active keeps Tremor on set 1 (the login's defaults).
      enter(zone, 25)
      settle(pid)
      assert info(pid).spec.sets[1].slots == %{0 => @tremor_base}
      assert info(pid).spec.sets[1].tiers == %{@tremor_base => 2}

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      settle(pid)
      assert info(pid).spells.action_set == [@tremor_base]
      assert Loadout.tier(info(pid).spec, @tremor_base) == 2

      # Away to set 0: Tremor leaves the book, not set 1's bar or its tier.
      Instance.spec_request(zone, @guid, {:set_spec, 0})
      settle(pid)
      info = info(pid)
      refute @tremor_base in BezgelorProtocol.AbilityPackets.present(info.spells.abilities)
      assert info.spec.sets[1].slots == %{0 => @tremor_base}
      assert info.spec.sets[1].tiers == %{@tremor_base => 2}
      assert Persistence.load(character).sets[1].slots == %{0 => @tremor_base}

      # And back: Tremor is on the bar at tier 2 again, with no edit of the set.
      Instance.spec_request(zone, @guid, {:set_spec, 1})
      settle(pid)
      info = info(pid)
      assert @tremor_base in info.spells.abilities
      assert info.spells.action_set == [@tremor_base]
      assert Loadout.tier(info.spec, @tremor_base) == 2
      assert Loadout.available_tier_points(info.spec, 1, 25) == Abilities.tier_points(25) - 1
    end

    test "one save can buy an AMP and tier the spell it places", %{zone: zone, pid: pid} do
      enter(zone, 25)
      refute @tremor_base in info(pid).spells.abilities
      amps = tremor_allocation()

      request(zone, [@tremor_base], amps: amps, tiers: [{@tremor_base, 2}])
      flush(pid)

      assert_receive {:sent, :server_action_set, data}
      assert {0, 1, 0x01} = action_set_fields(data)
      assert_receive {:sent, :server_amp_list, amp_data}
      assert {0, ^amps} = AmpWire.decode_amp_list(amp_data)
      info = info(pid)

      assert %{amps: ^amps, slots: %{0 => @tremor_base}, tiers: %{@tremor_base => 2}} =
               info.spec.sets[0]

      assert @tremor_base in info.spells.abilities
      assert Persistence.load(info.character).sets[0] == info.spec.sets[0]
    end

    test "an inactive set can tier a spell from its own AMPs", %{zone: zone, pid: pid} do
      character = %{id: @id, class: 1, level: 25}
      spec = Persistence.load(character)
      set1 = %{Loadout.set(spec, 1) | amps: tremor_allocation()}
      :ok = Persistence.save(@id, put_in(spec.sets[1], set1))

      enter(zone, 25)
      refute @tremor_base in info(pid).spells.abilities

      request(zone, [@tremor_base], spec: 1, tiers: [{@tremor_base, 2}])
      flush(pid)

      assert_receive {:sent, :server_action_set, data}
      assert {1, 1, 0x01} = action_set_fields(data)
      expected = %{set1 | slots: %{0 => @tremor_base}, tiers: %{@tremor_base => 2}}
      assert info(pid).spec.sets[1] == expected
      assert info(pid).spec.sets[0] == spec.sets[0]
      refute @tremor_base in info(pid).spells.abilities

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      flush(pid)
      assert info(pid).spells.action_set == [@tremor_base]
      assert Loadout.tier(info(pid).spec, @tremor_base) == 2

      Instance.leave(zone, @guid)
      flush(pid)
      enter(zone, 25)
      assert info(pid).spec.active == 1
      assert info(pid).spec.sets[1] == expected
      assert info(pid).spells.action_set == [@tremor_base]
    end

    test "an inactive set cannot use the active set's AMP grant", %{zone: zone, pid: pid} do
      character = %{id: @id, class: 1, level: 25}
      spec = Persistence.load(character)
      set0 = %{Loadout.set(spec, 0) | amps: tremor_allocation()}
      :ok = Persistence.save(@id, put_in(spec.sets[0], set0))

      enter(zone, 25)
      assert @tremor_base in info(pid).spells.abilities
      before = info(pid).spec

      request(zone, [@tremor_base], spec: 1, amps: [@crit_amp], tiers: [{@tremor_base, 2}])
      flush(pid)

      assert_receive {:sent, :server_action_set, data}
      assert {1, 1, 0x03} = action_set_fields(data)
      assert info(pid).spec == before
      assert Persistence.load(character) == before
    end

    defp tiered_tremor(set, tier) do
      %{
        set
        | amps: [@tremor_amp],
          slots: %{0 => @tremor_base, 1 => @reserves},
          tiers: %{@tremor_base => tier}
      }
    end

    for {kind, request} <- [
          respec: {:respec, %ClientRespecAmps{spec_index: 1, respec_type: 2, value: @tremor_amp}},
          commit: {:commit_amps, %ClientCommitAmpSpec{amps: []}}
        ] do
      test "an active AMP #{kind} republishes the pruned bar and refunded points", %{
        zone: zone,
        pid: pid
      } do
        character = %{id: @id, class: 1, level: 25}
        state = Persistence.load(character)
        set1 = tiered_tremor(Loadout.set(state, 1), 2)
        :ok = Persistence.save(@id, %{put_in(state.sets[1], set1) | active: 1})
        Wallet.set_memory(@id, 1_000_000)

        enter(zone, 25)
        assert @tremor_base in info(pid).spells.action_set
        total = Abilities.tier_points(25)
        assert Loadout.available_tier_points(info(pid).spec, 1, 25) == total - 1
        _ = sent()

        Instance.spec_request(zone, @guid, unquote(Macro.escape(request)))
        flush(pid)
        packets = sent()
        info = info(pid)
        expected = %{set1 | amps: [], slots: %{1 => @reserves}, tiers: %{}}
        assert info.spec.sets[1] == expected
        assert Persistence.load(character).sets[1] == expected
        refute @tremor_base in AbilityPackets.present(info.spells.abilities)

        bar = AbilityPackets.encode(AbilityPackets.action_set_packet(info.spec, 1, 25))
        assert Enum.count(packets, &(&1 == bar)) == 1
        assert points(packets) == [{total, total}]
      end
    end

    test "an inactive AMP respec refreshes only its bar without changing the active balance", %{
      zone: zone,
      pid: pid
    } do
      character = %{id: @id, class: 1, level: 25}
      spec = Persistence.load(character)
      set0 = tiered_tremor(Loadout.set(spec, 0), 3)
      set1 = tiered_tremor(Loadout.set(spec, 1), 2)
      :ok = Persistence.save(@id, %{spec | sets: %{0 => set0, 1 => set1}})
      Wallet.set_memory(@id, 1_000_000)

      enter(zone, 25)
      before = info(pid)
      assert @tremor_base in before.spells.abilities
      _ = sent()

      Instance.spec_request(
        zone,
        @guid,
        {:respec, %ClientRespecAmps{spec_index: 1, respec_type: 2, value: @tremor_amp}}
      )

      flush(pid)
      info = info(pid)
      expected = %{set1 | amps: [], slots: %{1 => @reserves}, tiers: %{}}
      assert info.spec.sets[1] == expected
      assert info.spec.sets[0] == set0
      assert info.spells.abilities == before.spells.abilities

      packets = sent()
      bar = AbilityPackets.encode(AbilityPackets.action_set_packet(info.spec, 1, 25))
      assert Enum.filter(packets, &(elem(&1, 0) == :server_action_set)) == [bar]
      refute :server_ability_book in opcodes(packets)
      assert points(packets) == []

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      flush(pid)
      total = Abilities.tier_points(25)
      assert points(sent()) == [{total, total}]
      assert info(pid).spells.action_set == [@reserves]

      Instance.leave(zone, @guid)
      flush(pid)
      enter(zone, 25)
      assert info(pid).spec.active == 1
      assert info(pid).spec.sets[0] == set0
      assert info(pid).spec.sets[1] == expected
      assert info(pid).spells.action_set == [@reserves]
    end

    defp points(packets) do
      for {:server_ability_points, data} <- packets, do: AmpWire.decode_ability_points(data)
    end
  end

  describe "switching action sets" do
    test "out of combat, to an open set and back; AMP auras follow the active set", %{zone: zone, pid: pid} do
      enter(zone)
      request(zone, [@reserves], amps: [@crit_amp])
      request(zone, [@relentless], spec: 1)
      settle(pid)
      assert @crit_spell in aura_spells(pid)
      _ = sent()

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      settle(pid)
      packets = sent()
      assert :server_spec_changed in opcodes(packets)
      info = info(pid)
      assert info.spec.active == 1
      assert info.spells.action_set == [@relentless]
      refute @crit_spell in aura_spells(pid)

      # a second click on the builder's arrows switches straight back, with no "in combat"
      # refusal (#2184)
      _ = sent()
      Instance.spec_request(zone, @guid, {:set_spec, 0})
      flush(pid)
      assert info(pid).spec.active == 0
      assert [{:server_spec_changed, data}] = Enum.filter(sent(), &(elem(&1, 0) == :server_spec_changed))
      assert {0, 0} = spec_changed_fields(data)
    end

    test "not in combat only", %{zone: zone, pid: pid} do
      enter(zone)
      fight(pid)
      _ = sent()

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      flush(pid)
      packets = sent()
      assert info(pid).spec.active == 0
      assert [{:server_spec_changed, data}] = Enum.filter(packets, &(elem(&1, 0) == :server_spec_changed))
      # still set 0, SpecError.InCombat (3)
      assert {0, 3} = spec_changed_fields(data)
    end

    test "the second set is locked below level 10", %{zone: zone, pid: pid} do
      enter(zone, 9)
      Instance.spec_request(zone, @guid, {:set_spec, 1})
      flush(pid)
      assert info(pid).spec.active == 0
    end
  end

  describe "class rating conversion auras (effect 145)" do
    @power_converter 727
    @power_converter_spell 58_994
    @eradicate 45_000
    @crit_severity 47
    @multihit_severity 60

    defp set_source_ratings(pid, crit_severity) do
      :sys.replace_state(pid, fn state ->
        update_in(
          state.player_info[@guid].properties,
          &Map.merge(&1, %{@crit_severity => crit_severity, @multihit_severity => 40.0})
        )
      end)
    end

    defp rating_with_conversion(pid) do
      properties = PlayerResources.effective_properties(info(pid))
      {properties[@crit_severity], properties[@multihit_severity]}
    end

    test "purchasing Power Converter adds half the source rating only in its active set", %{
      zone: zone,
      pid: pid
    } do
      enter(zone, 50, 4)
      set_source_ratings(pid, 200.0)
      assert rating_with_conversion(pid) == {200.0, 40.0}

      # Critical Hit III supplies the required three first-ring points via its rank chain.
      amps = AmpWire.cheapest_set(4, [628, @power_converter])
      assert @power_converter in amps
      Instance.spec_request(zone, @guid, {:commit_amps, %ClientCommitAmpSpec{amps: amps}})
      TestHelpers.wait_until(fn -> @power_converter_spell in aura_spells(pid) end)
      assert @power_converter in info(pid).spec.sets[0].amps
      assert rating_with_conversion(pid) == {200.0, 140.0}

      # A conversion follows a changed source rating without recasting the AMP.
      set_source_ratings(pid, 300.0)
      assert rating_with_conversion(pid) == {300.0, 190.0}

      Instance.spec_request(zone, @guid, {:set_spec, 1})
      TestHelpers.wait_until(fn -> @power_converter_spell not in aura_spells(pid) end)
      assert info(pid).spec.active == 1
      assert rating_with_conversion(pid) == {300.0, 40.0}

      Instance.spec_request(zone, @guid, {:set_spec, 0})
      TestHelpers.wait_until(fn -> @power_converter_spell in aura_spells(pid) end)
      assert info(pid).spec.active == 0
      assert rating_with_conversion(pid) == {300.0, 190.0}
    end

    test "Eradicate adds a quarter of the source rating until switching out", %{
      zone: zone,
      pid: pid
    } do
      enter(zone, 15, 2)
      set_source_ratings(pid, 200.0)
      TestHelpers.wait_until(fn -> rating_with_conversion(pid) == {200.0, 90.0} end)
      assert @eradicate in aura_spells(pid)

      Instance.spec_request(zone, @guid, {:set_stance, 1})
      TestHelpers.wait_until(fn -> @eradicate not in aura_spells(pid) end)
      assert rating_with_conversion(pid) == {200.0, 40.0}

      Instance.spec_request(zone, @guid, {:set_stance, 0})
      TestHelpers.wait_until(fn -> rating_with_conversion(pid) == {200.0, 90.0} end)
      assert @eradicate in aura_spells(pid)
    end
  end

  describe "stance" do
    for {class, stance, starting_passive, tank_passive} <- [
          {1, "Juggernaut", 44_926, 44_932},
          {2, "Provoke", 45_000, 41_504},
          {5, "Evasive", 45_057, 45_058}
        ] do
      test "#{stance} grants Strikethrough from Support Power until switching out", %{
        zone: zone,
        pid: pid
      } do
        enter(zone, 15, unquote(class))
        starting_passive = unquote(starting_passive)
        tank_passive = unquote(tank_passive)
        TestHelpers.wait_until(fn -> starting_passive in aura_spells(pid) end)

        :sys.replace_state(pid, fn state ->
          update_in(state.player_info[@guid].properties, &Map.merge(&1, %{32 => 10.0, 36 => 400.0}))
        end)

        assert PlayerResources.effective_properties(info(pid))[32] == 10.0
        Instance.spec_request(zone, @guid, {:set_stance, 1})

        periodic_aura = fn ->
          Enum.find(Map.values(info(pid).auras), fn aura ->
            match?(%{spell4_id: ^tank_passive, periodic: %{kind: :proxy, spell4_id: 83_330}}, aura)
          end)
        end

        TestHelpers.wait_until(fn -> periodic_aura.() != nil end)

        assert %{
                 effect_unique_id: id,
                 applied_at: applied_at,
                 next_tick_at: next_tick_at,
                 periodic: %{tick_ms: 5_000}
               } = periodic_aura.()

        # Its row has no delay: it ticks as it lands (maybe before this look), then every 5 s.
        assert next_tick_at in [applied_at, applied_at + 5_000]

        # Make the real stance aura due, then let the zone run its normal
        # periodic dispatch and cast the buff instead of waiting on wall time.
        :sys.replace_state(pid, fn state ->
          now = System.monotonic_time(:millisecond)
          state = put_in(state.player_info[@guid].auras[id].next_tick_at, now)
          {:noreply, state} = Instance.handle_info({:creature_tick, 1}, state)
          state
        end)

        TestHelpers.wait_until(fn -> 83_330 in aura_spells(pid) end)

        props = PlayerResources.effective_properties(info(pid))
        assert_in_delta props[32], 10.0 + props[36] * 0.25 * 0.8, 0.0001

        Instance.spec_request(zone, @guid, {:set_stance, 0})

        TestHelpers.wait_until(fn ->
          spells = aura_spells(pid)
          starting_passive in spells and tank_passive not in spells and 83_330 not in spells
        end)

        assert info(pid).spec.innate == 0
        assert PlayerResources.effective_properties(info(pid))[32] == 10.0
      end
    end

    test "the stance passive is on at entry; choosing another swaps it", %{zone: zone, pid: pid} do
      enter(zone)
      settle(pid)
      spells = fn -> aura_spells(pid) end
      assert 44926 in spells.()
      refute 44932 in spells.()

      Instance.spec_request(zone, @guid, {:set_stance, 1})
      settle(pid)
      assert info(pid).spec.innate == 1
      assert 44932 in spells.()
      refute 44926 in spells.()
      assert :server_stance_changed in opcodes(sent())
      assert Persistence.load(%{id: @id, class: 1, level: 15}).innate == 1
    end

    # The Warrior's "On Start" passive 46707: its Proc row gives Breaching Strikes' Fluff 54378 on
    # a critical (trigger 145).
    test "a Warrior enters with the class's On Start passive and its crit proc", %{zone: zone, pid: pid} do
      enter(zone)
      settle(pid)
      assert 46_707 in aura_spells(pid)

      assert Enum.any?(Map.values(info(pid).auras), fn
               %{spell4_id: 46_707, proc: %{trigger: 145, spell4_id: 54_378}} -> true
               _ -> false
             end)
    end

    test "a stance the class doesn't have is refused and the client is told the current one", %{zone: zone, pid: pid} do
      enter(zone)
      flush(pid)
      _ = sent()
      Instance.spec_request(zone, @guid, {:set_stance, 2})
      flush(pid)
      assert info(pid).spec.innate == 0
      assert [{:server_stance_changed, <<0>>}] = Enum.filter(sent(), &(elem(&1, 0) == :server_stance_changed))
    end
  end

  describe "levels and grants" do
    test "a level up tells the client its new tier points and AMP power; level 10 opens the second set", %{zone: zone, pid: pid} do
      enter(zone, 9)
      flush(pid)
      _ = sent()

      Instance.grant_xp_to(zone, @guid, 23_860, 0)
      flush(pid)
      flush(pid)
      packets = sent(200)
      assert :server_ability_points in opcodes(packets)
      assert :server_amp_power_update in opcodes(packets)
      # the second set's ServerActionSet, now unlocked
      assert Enum.any?(packets, fn
               {:server_action_set, data} -> match?({1, 1, 1}, action_set_fields(data))
               _ -> false
             end)
    end

    test "spell effects grant sets, inlaid AMPs and tier points", %{zone: zone, pid: pid} do
      enter(zone)
      flush(pid)
      _ = sent()

      Instance.spec_grant(zone, @guid, {:unlock_spec, 2})
      Instance.spec_grant(zone, @guid, {:unlock_amp, 20})
      Instance.spec_grant(zone, @guid, {:tier_points, 1})
      flush(pid)

      spec = info(pid).spec
      assert 2 in spec.unlocked_specs
      assert spec.unlocked_amps == [20]
      assert spec.bonus_tier_points == 1
      packets = opcodes(sent())
      assert :server_unlocked_amps in packets
      assert :server_ability_points in packets
      assert :server_action_set in packets
    end
  end

  describe "action bar shortcuts" do
    test "a game command is kept in the active set", %{zone: zone, pid: pid} do
      enter(zone)

      Instance.spec_request(
        zone,
        @guid,
        {:shortcut, %ClientNonSpellActionSetChanges{action_bar_index: 12, shortcut_type: 3, object_id: 26, spec_index: 0}}
      )

      flush(pid)
      assert info(pid).spec.sets[0].shortcuts == %{12 => {3, 26}}

      assert Persistence.load(%{id: @id, class: 1, level: 15}).sets[0].shortcuts == %{
               12 => {3, 26}
             }
    end

    test "a shortcut edit cannot change the saved bar of a locked set", %{zone: zone, pid: pid} do
      enter(zone)
      before = info(pid).spec
      character = %{id: @id, class: 1, level: 15}
      saved = Persistence.load(character)

      Instance.spec_request(
        zone,
        @guid,
        {:shortcut,
         %ClientNonSpellActionSetChanges{
           action_bar_index: 12,
           shortcut_type: 3,
           object_id: 26,
           spec_index: 2
         }}
      )

      assert info(pid).spec == before
      assert Persistence.load(character) == saved
    end
  end

  describe "the state survives re-entry" do
    test "tiers, AMPs, set and stance are what they were", %{zone: zone, pid: pid} do
      Wallet.set_memory(@id, 1_000_000)
      enter(zone)
      request(zone, [@reserves], tiers: [{@reserves, 2}], amps: [@crit_amp])
      Instance.spec_request(zone, @guid, {:set_stance, 1})
      flush(pid)
      before = info(pid).spec

      Instance.leave(zone, @guid)
      flush(pid)
      enter(zone)
      assert info(pid).spec == before
    end
  end

  # ServerActionSet's first bits, LSB first: spec 3, unlocked 2, result 6.
  defp action_set_fields(<<b0, b1, _::binary>>) do
    {Bitwise.band(b0, 7), Bitwise.band(Bitwise.bsr(b0, 3), 3), Bitwise.bsr(b0, 5) + Bitwise.bsl(Bitwise.band(b1, 7), 3)}
  end

  # ServerSpecChanged: index 3 bits, error 32 bits.
  defp spec_changed_fields(<<b0, b1, b2, b3, b4>>) do
    {Bitwise.band(b0, 7),
     Bitwise.bsr(b0, 3) + Bitwise.bsl(b1, 5) + Bitwise.bsl(b2, 13) + Bitwise.bsl(b3, 21) +
       Bitwise.bsl(Bitwise.band(b4, 7), 29)}
  end

  # ServerSpellUpdate: base 18 bits, tier 4, set index 3, activated 1 (LSB first).
  defp spell_update_fields(data) do
    reader = BezgelorProtocol.PacketReader.new(data)
    {:ok, base, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 18)
    {:ok, tier, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 4)
    {:ok, spec, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 3)
    {:ok, activated, _reader} = BezgelorProtocol.PacketReader.read_bits(reader, 1)
    {base, tier, spec, activated == 1}
  end

  # ServerAbilityBook: a uint32 count, then per entry Spell4Base 18 bits, tier 4, set 3.
  # The {set, tier} pairs of one ability.
  defp book_tiers(data, base) do
    alias BezgelorProtocol.PacketReader
    {:ok, count, reader} = PacketReader.read_uint32(PacketReader.new(data))

    {entries, _} =
      Enum.map_reduce(1..count//1, reader, fn _, r ->
        {:ok, b, r} = PacketReader.read_bits(r, 18)
        {:ok, tier, r} = PacketReader.read_bits(r, 4)
        {:ok, spec, r} = PacketReader.read_bits(r, 3)
        {{b, spec, tier}, r}
      end)

    for {^base, spec, tier} <- entries, do: {spec, tier}
  end

  defp assert_tremor_added(packets, slots, slot) do
    assert [{:ability_slots_changed, ^slots}, {:server_item_add, payload}] =
             Enum.filter(packets, fn {kind, _} -> kind in [:ability_slots_changed, :server_item_add] end)

    assert ability_item_fields(payload) == {@tremor_base, {4, slot}}
  end

  defp ability_item_fields(payload) do
    reader = BezgelorProtocol.PacketReader.new(payload)
    {:ok, _guid, reader} = BezgelorProtocol.PacketReader.read_uint64(reader)
    {:ok, _unused, reader} = BezgelorProtocol.PacketReader.read_uint64(reader)
    {:ok, base, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 18)
    {base, ability_location_fields(reader)}
  end

  # Ability items and ServerAbilityRemove both encode Location 9 bits, then BagIndex 32 bits.
  defp ability_location_fields(reader) do
    {:ok, location, reader} = BezgelorProtocol.PacketReader.read_bits(reader, 9)
    {:ok, index, _reader} = BezgelorProtocol.PacketReader.read_bits(reader, 32)
    {location, index}
  end
end
