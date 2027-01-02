defmodule BezgelorWorld.DeathZoneTest.Actor do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:act, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.DeathZoneTest do
  @moduledoc """
  The death flow in real zone instances (`BezgelorWorld.Zone.DeathHooks`, GitHub #100):
  the dialog's countdown, Wake Here with its cost and cooldown under the gentle and the
  retail values, the token option while it cools down, Holo-Crypt, Exit Instance, another
  player's resurrection and the auto-release timer. Every packet the fake players receive
  is checked by the client oracle when it is available (`BezgelorWorld.ScriptCase`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ClientRequestActionSetChanges, ServerEntityStatUpdateFloat}
  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.Death
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Spell.Vital
  alias BezgelorWorld.Zone.{Pets, PvpHooks}

  @northern_wilds 426
  @protogames_academy 3173
  @kel_voreth 1336
  @crimelords 1323
  # Expedition without a Holo-Crypt or a defined start.
  @instance_test_world 37
  @walatiki 797
  @warplots_map 1610
  @level 3

  setup do
    saved = for key <- [:death_penalty, :death_overrides, :ability_store, :death_ghost], do: {key, Application.get_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :ability_store, :memory)

    on_exit(fn ->
      for {key, value} <- saved,
          do: if(value == nil, do: Application.delete_env(:bezgelor_world, key), else: Application.put_env(:bezgelor_world, key, value))
    end)

    :ok
  end

  # The rules of a mode, with the countdown shortened so the test need not wait 5 s.
  defp rules(mode, overrides \\ %{}) do
    Application.put_env(:bezgelor_world, :death_penalty, mode)
    Application.put_env(:bezgelor_world, :death_overrides, overrides)
  end

  defp open_world, do: start_zone(world_id: @northern_wilds, instance_id: 800_000 + System.unique_integer([:positive]))

  defp die(zone, guid) do
    assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    await_dead_show()
  end

  # The death window, skipping the "alive" show a previous wake left in the inbox.
  defp await_dead_show do
    case show(await_packet(:server_resurrection_show)) do
      %{dead: 1} = s -> s
      _alive -> await_dead_show()
    end
  end

  # ServerResurrectionShow's fields (client unpack 0x14008def0).
  defp show(payload) do
    {values, _} =
      Enum.map_reduce([32, 32, 32, 1, 8, 1, 32, 32], PacketReader.new(payload), fn bits, r ->
        {:ok, v, r} = PacketReader.read_bits(r, bits)
        {v, r}
      end)

    [ghost, cost, countdown, dead, flags, caster, wake_here, force] = values

    %{ghost: ghost, cost: cost, countdown: countdown, dead: dead, flags: flags, caster: caster, wake_here_ms: wake_here, force_ms: force}
  end

  # ServerMovementControl: ticket 32, immediate 1, unit 32 (client unpack 0x1400b09d0).
  defp control_unit(payload) do
    {:ok, _ticket, r} = PacketReader.read_bits(PacketReader.new(payload), 32)
    {:ok, _immediate, r} = PacketReader.read_bits(r, 1)
    {:ok, unit, _} = PacketReader.read_bits(r, 32)
    unit
  end

  # ServerEntityDestroy: unit 32 first.
  defp destroyed(payload) do
    {:ok, unit, _} = PacketReader.read_bits(PacketReader.new(payload), 32)
    unit
  end

  defp health(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    e.health
  end

  defp max_health(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    e.max_health
  end

  defp set_focus(zone, guid, value) do
    :sys.replace_state(zone_server(zone), fn state ->
      update_in(state.player_info[guid], fn info ->
        # Use a non-default cap and stop either form of passive Focus recovery.
        %{
          info
          | properties: Map.merge(info.properties, %{5 => 840.0, 107 => 0.0, 108 => 0.0}),
            vitals: Map.put(info.vitals, Vital.focus(), value)
        }
      end)
    end)
  end

  # The status of a public event's objective as a dead player's Holo-Crypt reads it (2 succeeded), or nil.
  defp objective(zone, guid, id) do
    state = :sys.get_state(zone_server(zone))
    BezgelorWorld.Zone.PublicEvents.unit_view(state, guid).public_event_objectives[id]
  end

  defp checkpoint_zone(world, kind) do
    start_zone(
      world_id: world,
      instance_id: 800_000 + System.unique_integer([:positive]),
      scripts: [{:map, :all, __MODULE__.Actor, nil}],
      instance: %{kind: kind, difficulty: 0, owner: {:solo, 1}}
    )
  end

  # With enough health for what stands near; the kill takes all of it.
  defp enter_unhurt(zone, id, position),
    do:
      enter(zone, connection(),
        id: id,
        position: position,
        health: 100_000_000,
        character: [level: 25]
      )

  # Where "Wake at Holo-Crypt" leads.
  defp wake_at(zone, guid) do
    die(zone, guid)
    Instance.resurrect(zone, guid, Death.flag(:holocrypt))
    {world, _} = zone

    assert_receive {:teleport_to, %{source: :holocrypt, world_id: ^world, position: position}},
                   5_000

    position
  end

  # Runs the event with one objective done, and ends it.
  defp finish_event(zone, guid, event, objective) do
    act = fn actions -> Instance.scripts(zone, {:signal_maps, :act, actions}) end
    act.([{:public_event, :start, event}])
    assert eventually(fn -> is_integer(objective(zone, guid, objective)) end, 5_000)

    act.([
      {:public_event, :activate, event, objective},
      {:public_event, :succeed, event, objective},
      {:public_event, :complete, event, :success}
    ])

    finished = fn ->
      :sys.get_state(zone_server(zone))
      |> BezgelorWorld.Zone.PublicEvents.summaries()
      |> Map.get(event)
    end

    assert eventually(fn -> finished.().status == :success end, 5_000)
    assert Enum.find(finished.().objective_states, &(&1.id == objective)).status == :succeeded
    assert objective(zone, guid, objective) == nil, "the event is over"
  end

  defp zone_server({world, instance}), do: Instance.via_tuple(world, instance)

  defp assert_revived_focus(zone, guid, before, expected) do
    state = :sys.get_state(zone_server(zone))
    assert state.player_info[guid].ghost == nil
    assert Vital.value(state.player_info[guid], Vital.focus()) == expected

    stat = %ServerEntityStatUpdateFloat{unit_id: guid, stat: Vital.stat(Vital.focus()), value: expected}
    {:ok, writer} = ServerEntityStatUpdateFloat.write(stat, PacketWriter.new())
    packet = PacketWriter.to_binary(writer)

    if before == expected do
      refute_receive {:sent, :server_entity_stat_update_float, ^packet, _}
    else
      assert_receive {:sent, :server_entity_stat_update_float, ^packet, :ok}, 2_000
    end
  end

  describe "gentle (the default)" do
    test "the dialog: a 5 s countdown, Wake Here for 10 copper a level, Holo-Crypt, a 10 min auto-release" do
      rules(:gentle)
      zone = open_world()
      guid = enter(zone, connection(), character: [level: @level])
      collect_packets(200)

      s = die(zone, guid)
      assert s.dead == 1
      assert s.countdown in 4_000..5_000
      assert s.cost == 10 * @level
      assert s.flags == Death.flag(:wake_here) + Death.flag(:holocrypt)
      assert s.wake_here_ms == 0
      assert s.force_ms in 599_000..600_000
      # It stays its corpse: no ghost unit (Zone.Instance `ghost_unit?/0`).
      assert s.ghost == 0

      # During the countdown every choice is refused, and the dialog comes back.
      Instance.resurrect(zone, guid, Death.flag(:wake_here))
      assert show(await_packet(:server_resurrection_show)).countdown in 4_000..5_000
      assert health(zone, guid) == 0
    end

    test "with a ghost unit (config :death_ghost): the dialog told the player is alive, control back to the body, then the ghost goes" do
      rules(:gentle, %{countdown_ms: 0})
      Application.put_env(:bezgelor_world, :death_ghost, true)
      zone = open_world()
      Wallet.set_memory(7_701, 1_000)
      guid = enter(zone, connection(), character: [level: @level])
      collect_packets(200)

      # Dying: the ghost appears and the player controls it.
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      died = collect_packets(300)
      ops = Enum.map(died, &elem(&1, 0))
      assert :server_entity_death_state in ops and :server_entity_create in ops
      {_, control} = Enum.find(died, &(elem(&1, 0) == :server_movement_control))
      {_, show_payload} = Enum.find(died, &(elem(&1, 0) == :server_resurrection_show))
      ghost = show(show_payload).ghost
      assert ghost != 0 and ghost != guid
      assert control_unit(control) == ghost

      Instance.resurrect(zone, guid, Death.flag(:wake_here))
      woke = collect_packets(300)
      ops = Enum.map(woke, &elem(&1, 0))
      order = fn op -> Enum.find_index(ops, &(&1 == op)) end

      {_, alive} = Enum.find(woke, &(elem(&1, 0) == :server_resurrection_show))
      assert show(alive).dead == 0
      {_, back} = Enum.find(woke, &(elem(&1, 0) == :server_movement_control))
      assert control_unit(back) == guid
      {_, destroy} = Enum.find(woke, &(elem(&1, 0) == :server_entity_destroy))
      assert destroyed(destroy) == ghost

      # The death state, then the alive dialog state, then control, and only then the destroy.
      assert order.(:server_entity_death_state) < order.(:server_resurrection_show)
      assert order.(:server_resurrection_show) < order.(:server_movement_control)
      assert order.(:server_movement_control) < order.(:server_entity_destroy)
    end

    test "a Holo-Crypt wake in the same world asks the connection for the full world change" do
      rules(:gentle, %{countdown_ms: 0})
      zone = open_world()
      guid = enter(zone, connection(), character: [level: @level])
      collect_packets(200)

      die(zone, guid)
      Instance.resurrect(zone, guid, Death.flag(:holocrypt))
      assert_receive {:teleport_to, %{source: :holocrypt, world_id: @northern_wilds, world_change: true} = location}, 2_000
      refute BezgelorProtocol.Teleport.in_world?(%{world_id: @northern_wilds, entity_guid: guid, instance_id: 1}, location)
    end

    # Farside (1421): the Holo-Crypts stand in the client's map alone, no capture has one. The wake is at the nearest one
    # of the player's side, in the zone, never in the faction's starting zone.
    test "a Holo-Crypt wake in Farside is at the nearest Holo-Crypt of its map" do
      rules(:gentle, %{countdown_ms: 0})
      zone = start_zone(world_id: 1421, instance_id: 800_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(),
          character: [level: 30],
          position: {4500.0, -713.0, -5600.0}
        )

      collect_packets(200)

      die(zone, guid)
      Instance.resurrect(zone, guid, Death.flag(:holocrypt))

      assert_receive {:teleport_to, %{source: :holocrypt, world_id: 1421, position: position}},
                     2_000

      # The Exiles' (prop 4696035); the Dominion's is farther (4696037).
      assert position == {4320.39, -714.4, -5708.05}
    end

    # Palaver Point (3519) has one in the client's map alone too (prop 7300397); `/c stuck` leads out of the place
    # (`BezgelorWorld.StuckTest`).
    for {name, faction} <- [{"an Exile", 167}, {"a Dominion player", 166}] do
      test "Palaver Point: #{name} who chooses the Holo-Crypt wakes there" do
        {zone, guid} = die_in_palaver_point(unquote(faction), %{countdown_ms: 0})
        Instance.resurrect(zone, guid, Death.flag(:holocrypt))
        assert_woke_at_the_crypt()
      end

      test "Palaver Point: the auto-release wakes #{name} at the Holo-Crypt" do
        die_in_palaver_point(unquote(faction), %{countdown_ms: 0, force_rez_ms: 300})
        assert_woke_at_the_crypt()
      end
    end

    # Beside the marker of Captain Ollo'nais (WorldLocation2 53097).
    defp die_in_palaver_point(faction, overrides) do
      rules(:gentle, overrides)
      zone = start_zone(world_id: 3519, instance_id: 800_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(),
          character: [level: 50, faction_id: faction],
          position: {660.0, -6.3, -790.0}
        )

      collect_packets(200)
      die(zone, guid)
      {zone, guid}
    end

    defp assert_woke_at_the_crypt do
      assert_receive {:teleport_to, %{source: :holocrypt, world_id: 3519, position: position}},
                     3_000

      assert position == {698.51, -1.59, -920.69}
    end

    test "Wake Here raises low Focus to half but does not reduce higher Focus" do
      rules(:gentle, %{countdown_ms: 0, cost: 0, wake_here_cooldown_ms: 0})
      zone = open_world()
      guid = enter(zone, connection(), character: [level: @level, class: 4])
      collect_packets(200)

      for {before, expected} <- [{100.0, 420.0}, {700.0, 700.0}] do
        set_focus(zone, guid, before)
        die(zone, guid)

        Instance.resurrect(zone, guid, Death.flag(:wake_here))
        assert_receive {:sent, :server_resurrection_show, alive, :ok}, 2_000
        assert show(alive).dead == 0
        assert_revived_focus(zone, guid, before, expected)
      end
    end

    test "Engineer bot replacement leaves a slot free and death clears both slots" do
      rules(:gentle, %{countdown_ms: 0})
      zone = start_zone()
      engineer = 7_719
      Wallet.set_memory(engineer, 1_000)
      guid = enter(zone, connection(), id: engineer, character: [class: 2, level: 15])
      artillery = 42_814
      bruiser = 42_894
      diminisher = 42_833

      for spell <- [artillery, bruiser, diminisher] do
        assert %{prerequisiteIdCasterCast: 23_199} = Store.get_spell4_casting(spell)
      end

      first_artillery = summon_bot(zone, guid, artillery)
      assert eventually(fn -> limiter_stacks(zone, guid) == 1 end, 2_000)
      await_bot_cooldowns(zone, guid, [artillery])

      replacement = summon_bot(zone, guid, artillery)
      refute replacement == first_artillery
      assert Instance.get_creature(zone, first_artillery) == nil
      # The replacement's separate limiter cast has had time to run, too.
      await_bot_cooldowns(zone, guid, [artillery])
      assert pet_guids(zone, guid) == MapSet.new([replacement])
      assert limiter_stacks(zone, guid) == 1

      bruiser_pet = summon_bot(zone, guid, bruiser)
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)
      original_bots = [replacement, bruiser_pet]
      assert pet_guids(zone, guid) == MapSet.new(original_bots)

      Instance.cast_spell(zone, guid, %{spell4_id: diminisher})
      reader = PacketReader.new(await_packet(:server_spell_cast_result))
      assert {:ok, _, reader} = PacketReader.read_uint32(reader)
      assert {:ok, ^diminisher, reader} = PacketReader.read_bits(reader, 18)
      assert {:ok, 0x97, _reader} = PacketReader.read_bits(reader, 9)
      assert pet_guids(zone, guid) == MapSet.new(original_bots)
      assert limiter_stacks(zone, guid) == 2

      # Give the fixture the permanent Eradicate stance independently of entry.
      Instance.cast_spell(zone, guid, %{spell4_id: 45_000, user_initiated: false})

      assert eventually(
               fn ->
                 Enum.any?(
                   Instance.spell_state(zone, guid).auras,
                   &match?(%{spell4_id: 45_000, remaining_ms: nil}, &1)
                 )
               end,
               2_000
             )

      die(zone, guid)
      assert Enum.all?(original_bots, &(Instance.get_creature(zone, &1) == nil))
      assert limiter_stacks(zone, guid) == 0
      assert Enum.any?(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == 45_000))

      Instance.resurrect(zone, guid, Death.flag(:wake_here))
      assert eventually(fn -> health(zone, guid) > 0 end, 2_000)
      # Both summon spells have a one-second cooldown. The limiter's absence,
      # not a cooldown reset, must be what permits the summons after revival.
      await_bot_cooldowns(zone, guid, [artillery, bruiser])

      new_artillery = summon_bot(zone, guid, artillery)
      assert eventually(fn -> limiter_stacks(zone, guid) == 1 end, 2_000)
      new_bruiser = summon_bot(zone, guid, bruiser)
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)
      refute new_artillery in original_bots
      refute new_bruiser in original_bots
      assert pet_guids(zone, guid) == MapSet.new([new_artillery, new_bruiser])

      await_bot_cooldowns(zone, guid, [artillery, bruiser])
      assert %{cast_id: limiter_cast} =
               Enum.find(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == 56_487))

      {world, instance} = zone
      via = Instance.via_tuple(world, instance)
      :sys.replace_state(via, &Pets.dismiss_spell(&1, guid, artillery))

      assert <<^new_artillery::little-32>> = await_packet(:server_pet_despawned)
      assert <<1::little-32, ^limiter_cast::little-32, ^guid::little-32, 1::little-32>> =
               await_packet(:server_spell_buffs_update)

      assert Instance.get_creature(zone, new_artillery) == nil
      assert pet_guids(zone, guid) == MapSet.new([new_bruiser])
      assert limiter_stacks(zone, guid) == 1

      new_diminisher = summon_bot(zone, guid, diminisher)
      assert pet_guids(zone, guid) == MapSet.new([new_bruiser, new_diminisher])
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)
    end

    test "Wake Here after the countdown: paid, half health, then a 2 min cooldown and the token option" do
      rules(:gentle, %{countdown_ms: 100})
      zone = open_world()
      character_id = 7_701
      Wallet.set_memory(character_id, 1_000)
      guid = enter(zone, connection(), character: [level: @level])
      collect_packets(200)

      die(zone, guid)
      Process.sleep(150)
      Instance.resurrect(zone, guid, Death.flag(:wake_here))
      await_packet(:server_entity_death_state)
      # Half of max health; a regeneration tick may land before the read.
      half = div(max_health(zone, guid), 2)
      assert health(zone, guid) in half..(half + div(max_health(zone, guid), 50))
      assert Wallet.credits(character_id) == 1_000 - 10 * @level

      # The next death: Wake Here shows its cooldown, the token button joins it.
      s = die(zone, guid)
      assert s.wake_here_ms in 110_000..120_000
      assert s.flags == Death.flag(:wake_here) + Death.flag(:holocrypt) + Death.flag(:wake_here_token)
      Process.sleep(150)

      Instance.resurrect(zone, guid, Death.flag(:wake_here))
      assert show(await_packet(:server_resurrection_show)).wake_here_ms > 100_000
      assert health(zone, guid) == 0

      # Holo-Crypt is free: full health, then the teleport to the nearest one.
      Instance.resurrect(zone, guid, Death.flag(:holocrypt))
      assert_receive {:teleport_to, %{source: :holocrypt, world_id: @northern_wilds}}, 2_000
      assert health(zone, guid) == max_health(zone, guid)
      assert Wallet.credits(character_id) == 1_000 - 10 * @level
    end

    test "Wake Here without the money is refused and the dialog comes back" do
      rules(:gentle, %{countdown_ms: 0})
      zone = open_world()
      Wallet.set_memory(7_701, 5)
      guid = enter(zone, connection(), character: [level: @level])
      collect_packets(200)

      die(zone, guid)
      Instance.resurrect(zone, guid, Death.flag(:wake_here))
      assert show(await_packet(:server_resurrection_show)).cost == 30
      assert health(zone, guid) == 0
    end

    # Manual test E6 (1.1.3): a level gained while dead (a GM grant here; kill XP from a
    # group kill or a damage-over-time finishing the creature the same way) left the corpse
    # at health 1, so every wake (GM revive, Wake Here, another player's) found no corpse to
    # stand up and the player stayed dead while the server logged the wake.
    test "a level gained while dead keeps the corpse dead, and it can still be woken" do
      rules(:gentle, %{countdown_ms: 0})
      zone = open_world()
      guid = enter(zone, connection(), character: [level: @level])
      collect_packets(200)

      die(zone, guid)
      Instance.grant_xp(zone, guid, 100_000, 1)
      {:ok, leveled} = Instance.get_entity(zone, guid)
      assert leveled.level > @level
      assert leveled.health == 0

      assert {:ok, :revived} = Instance.death_admin(zone, guid, :revive)
      await_packet(:server_entity_death_state)
      assert health(zone, guid) == max_health(zone, guid)
      assert show(await_packet(:server_resurrection_show)).dead == 0
    end

    test "the auto-release timer wakes the player at a Holo-Crypt" do
      rules(:gentle, %{force_rez_ms: 150})
      zone = open_world()
      guid = enter(zone, connection(), character: [level: @level])
      collect_packets(200)

      assert die(zone, guid).force_ms in 50..150
      assert_receive {:teleport_to, %{source: :holocrypt}}, 2_000
      assert health(zone, guid) == max_health(zone, guid)
    end
  end

  describe "Engineer bot limit" do
    test "explicitly self-targeted Repairbot can replace itself at the cap" do
      zone = start_zone()
      guid = enter(zone, connection(), id: 7_724, character: [class: 2, level: 22])
      repairbot = 42_810
      request = %{spell4_id: repairbot, target_id: guid}

      assert %{prerequisiteIdCasterCast: 23_199, prerequisiteIdTargetCast: 23_199} =
               Store.get_spell4_casting(repairbot)

      Instance.cast_spell(zone, guid, request)
      first = await_bot_spawn(repairbot)
      bruiser = summon_bot(zone, guid, 42_894)
      assert pet_guids(zone, guid) == MapSet.new([first, bruiser])
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)
      await_bot_cooldowns(zone, guid, [repairbot])

      Instance.cast_spell(zone, guid, request)
      assert_receive {:sent, :server_pet_despawned, <<^first::little-32>>, :ok}, 2_000
      replacement = await_bot_spawn(repairbot)
      refute replacement == first
      assert Instance.get_creature(zone, first) == nil
      assert pet_guids(zone, guid) == MapSet.new([replacement, bruiser])
      assert limiter_stacks(zone, guid) == 2
    end

    # The client's button casts the bot's ability only while a pet of that very rank's summon is out
    # (0x1405a4b80, 0x1403a8000). For any other rank it is the summon again, and with two bots out the
    # client refuses that press itself (prerequisite 23199, its sum of the limiter's stacks, 0x1404a4f60):
    # a bot left out at its old rank could be neither ordered nor summoned again (a player, 2026-12-26).
    test "a bot whose summon changes rank goes, and its button summons the new rank" do
      zone = start_zone()
      guid = enter(zone, connection(), id: 7_723, character: [class: 2, level: 22])
      artillery = 27_002
      bruiser = 27_082
      rank_one = 42_814
      rank_two = 56_249
      rank_three = 56_250
      actions = [artillery, bruiser]

      assert request_bot_action_set(zone, guid, actions) == 1
      first = summon_bot(zone, guid, rank_one, artillery)
      assert eventually(fn -> limiter_stacks(zone, guid) == 1 end, 2_000)
      await_bot_cooldowns(zone, guid, [rank_one])

      assert request_bot_action_set(zone, guid, actions, [{artillery, 2}]) == 1
      assert pet_guids(zone, guid) == MapSet.new()
      assert Instance.get_creature(zone, first) == nil
      assert limiter_stacks(zone, guid) == 0
      assert <<^first::little-32>> = await_packet(:server_pet_despawned)
      upgraded = summon_bot(zone, guid, rank_two, artillery)
      assert pet_guids(zone, guid) == MapSet.new([upgraded])
      assert eventually(fn -> limiter_stacks(zone, guid) == 1 end, 2_000)

      bruiser_pet = summon_bot(zone, guid, 42_894, bruiser)
      assert pet_guids(zone, guid) == MapSet.new([upgraded, bruiser_pet])
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)

      # A save that leaves both ranks as they are keeps both bots.
      assert request_bot_action_set(zone, guid, actions, [{artillery, 2}]) == 1
      assert pet_guids(zone, guid) == MapSet.new([upgraded, bruiser_pet])
      assert limiter_stacks(zone, guid) == 2

      # With two out, only the bot whose rank changes goes, and the client is told one is left.
      await_bot_cooldowns(zone, guid, [rank_two])
      assert %{cast_id: limiter_cast} = Enum.find(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == 56_487))
      collect_packets(100)
      assert request_bot_action_set(zone, guid, actions, [{artillery, 3}]) == 1
      assert_receive {:sent, :server_pet_despawned, <<^upgraded::little-32>>, :ok}, 2_000

      assert_receive {:sent, :server_spell_buffs_update,
                      <<1::little-32, ^limiter_cast::little-32, ^guid::little-32, 1::little-32>>, :ok},
                     2_000

      assert pet_guids(zone, guid) == MapSet.new([bruiser_pet])
      assert Instance.get_creature(zone, upgraded) == nil
      assert limiter_stacks(zone, guid) == 1

      new_rank = summon_bot(zone, guid, rank_three, artillery)
      assert pet_guids(zone, guid) == MapSet.new([new_rank, bruiser_pet])
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)
    end

    test "replacing a summon on the active action set frees only that bot's slot" do
      zone = start_zone()
      guid = enter(zone, connection(), id: 7_722, character: [class: 2, level: 22])
      artillery = 27_002
      bruiser = 27_082
      diminisher = 27_021

      assert request_bot_action_set(zone, guid, [artillery, bruiser]) == 1
      artillery_pet = summon_bot(zone, guid, 42_814, artillery)
      bruiser_pet = summon_bot(zone, guid, 42_894, bruiser)
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)
      both = MapSet.new([artillery_pet, bruiser_pet])
      assert pet_guids(zone, guid) == both

      # A rejected duplicate-slot request does not touch either live bot.
      assert request_bot_action_set(zone, guid, [artillery, diminisher, diminisher]) == 0x0D
      assert pet_guids(zone, guid) == both
      assert limiter_stacks(zone, guid) == 2

      assert request_bot_action_set(zone, guid, [artillery, diminisher]) == 1
      assert pet_guids(zone, guid) == MapSet.new([artillery_pet])
      assert Instance.get_creature(zone, bruiser_pet) == nil
      assert <<^bruiser_pet::little-32>> = await_packet(:server_pet_despawned)
      assert limiter_stacks(zone, guid) == 1

      diminisher_pet = summon_bot(zone, guid, 42_833, diminisher)
      assert pet_guids(zone, guid) == MapSet.new([artillery_pet, diminisher_pet])
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)
    end

    test "Artillerybot's legacy rank is refused without cooldown but can replace itself at the cap" do
      zone = start_zone()
      guid = enter(zone, connection(), id: 7_720, character: [class: 2, level: 22])
      artillery = 56_251
      bruiser = 42_894
      diminisher = 42_833

      assert %{prerequisiteIdCasterCast: 15_375} = Store.get_spell4_casting(artillery)
      bruiser_pet = summon_bot(zone, guid, bruiser)
      diminisher_pet = summon_bot(zone, guid, diminisher)
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)

      client_cast_id = 37
      Instance.cast_spell(zone, guid, %{spell4_id: artillery, client_cast_id: client_cast_id})

      assert_receive {:sent, :server_spell_cast_result,
                      <<^client_cast_id::little-32, _::binary>> = payload, :ok},
                     2_000

      assert {:ok, ^client_cast_id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
      assert {:ok, ^artillery, reader} = PacketReader.read_bits(reader, 18)
      assert {:ok, 0x97, _reader} = PacketReader.read_bits(reader, 9)

      refute Map.has_key?(Instance.spell_state(zone, guid).cooldowns, artillery)
      assert pet_guids(zone, guid) == MapSet.new([bruiser_pet, diminisher_pet])
      assert limiter_stacks(zone, guid) == 2

      :sys.replace_state(zone_process(zone), &Pets.dismiss_spell(&1, guid, diminisher))
      artillery_pet = summon_bot(zone, guid, artillery)
      assert pet_guids(zone, guid) == MapSet.new([bruiser_pet, artillery_pet])

      await_bot_cooldowns(zone, guid, [artillery])
      replacement = summon_bot(zone, guid, artillery)
      refute replacement == artillery_pet
      assert Instance.get_creature(zone, artillery_pet) == nil
      assert pet_guids(zone, guid) == MapSet.new([bruiser_pet, replacement])
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)
    end

    test "two bot casts admitted before either spawns cannot fill the same last slot" do
      zone = start_zone()
      guid = enter(zone, connection(), id: 7_721, character: [class: 2, level: 22])
      bruiser_pet = summon_bot(zone, guid, 42_894)
      assert eventually(fn -> limiter_stacks(zone, guid) == 1 end, 2_000)
      via = zone_process(zone)
      contenders = [42_814, 42_833]

      # Both cast requests reach the zone mailbox before either can schedule execution.
      :ok = :sys.suspend(via)

      try do
        for spell <- contenders do
          assert %{prerequisiteIdCasterCast: 23_199} = Store.get_spell4_casting(spell)
          Instance.cast_spell(zone, guid, %{spell4_id: spell})
        end
      after
        :ok = :sys.resume(via)
      end

      casts = Map.new(contenders, &{await_bot_cast_start(&1), &1})
      assert_receive {:sent, :server_spell_interrupted1, payload, :ok}, 2_000
      assert {:ok, refused_id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
      assert {:ok, 0x97, _reader} = PacketReader.read_bits(reader, 9)
      refused_spell = Map.fetch!(casts, refused_id)
      await_bot_casts(zone, guid, Map.keys(casts))

      refute Map.has_key?(Instance.spell_state(zone, guid).cooldowns, refused_spell)
      pets = pet_guids(zone, guid)
      assert MapSet.size(pets) == 2
      assert MapSet.member?(pets, bruiser_pet)
      assert eventually(fn -> limiter_stacks(zone, guid) == 2 end, 2_000)

      # A server-triggered cast skips player admission, but spawn still enforces the limit.
      Instance.cast_spell(zone, guid, %{spell4_id: refused_spell, user_initiated: false})
      await_bot_casts(zone, guid, [await_bot_cast_start(refused_spell)])
      assert pet_guids(zone, guid) == pets
    end
  end

  defp request_bot_action_set(zone, guid, actions, tiers \\ []) do
    request = %ClientRequestActionSetChanges{actions: actions, action_tiers: tiers}
    Instance.spec_request(zone, guid, {:changes, request})

    # The pet despawn can precede the action-set acknowledgement, so leave it in the mailbox.
    assert_receive {:sent, :server_action_set, payload, :ok}, 2_000
    assert {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(payload), 3)
    assert {:ok, 1, reader} = PacketReader.read_bits(reader, 2)
    assert {:ok, result, _reader} = PacketReader.read_bits(reader, 6)
    result
  end

  defp summon_bot(zone, guid, spell, base \\ nil) do
    request = if base, do: %{spell4_base_id: base, tier: 1, target_id: 0}, else: %{spell4_id: spell}
    Instance.cast_spell(zone, guid, request)
    await_bot_spawn(spell)
  end

  defp await_bot_spawn(spell) do
    reader = PacketReader.new(await_packet(:server_pet_spawned))
    assert {:ok, pet, reader} = PacketReader.read_uint32(reader)
    assert {:ok, ^spell, _reader} = PacketReader.read_bits(reader, 18)
    pet
  end

  defp await_bot_cast_start(spell) do
    <<cast_id::little-32, _::binary>> = await_spell_start(spell)
    cast_id
  end

  defp await_bot_casts(zone, guid, cast_ids) do
    assert eventually(
             fn ->
               state = :sys.get_state(zone_process(zone))
               pending = state.player_info[guid].caster.pending
               Enum.all?(cast_ids, &(not Map.has_key?(pending, &1)))
             end,
             2_000
           )
  end

  defp await_bot_cooldowns(zone, guid, spells) do
    assert eventually(
             fn ->
               cooldowns = Instance.spell_state(zone, guid).cooldowns
               Enum.all?(spells, &(not Map.has_key?(cooldowns, &1)))
             end,
             2_000
           )
  end

  defp zone_process({world, instance}), do: Instance.via_tuple(world, instance)

  defp pet_guids(zone, guid) do
    state = :sys.get_state(zone_process(zone))
    state.player_info[guid] |> Map.get(:pets, %{}) |> Map.keys() |> MapSet.new()
  end

  defp limiter_stacks(zone, guid) do
    auras = Instance.spell_state(zone, guid).auras
    Enum.sum(for %{spell4_id: 56_487, stacks: stacks} <- auras, do: stacks)
  end

  describe "retail" do
    test "a 10 s countdown, a level-squared cost and, once used, a one-hour cooldown for a free account" do
      rules(:retail, %{countdown_ms: 0})
      zone = open_world()
      Wallet.set_memory(7_701, 1_000)
      guid = enter(zone, connection(), character: [level: @level])
      collect_packets(200)

      s = die(zone, guid)
      assert s.cost == 4 * @level * @level
      assert s.force_ms in 1_799_000..1_800_000

      Instance.resurrect(zone, guid, Death.flag(:wake_here))
      await_packet(:server_entity_death_state)
      assert Wallet.credits(7_701) == 1_000 - 36

      assert die(zone, guid).wake_here_ms in 3_500_000..3_600_000
    end
  end

  describe "instances" do
    test "a Holo-Crypt wake with no destination restores Focus in place" do
      rules(:gentle, %{countdown_ms: 0})
      zone = start_zone(world_id: @instance_test_world)
      position = {20.0, 10.0, 30.0}
      guid = enter(zone, connection(), position: position, character: [class: 4])
      collect_packets(200)
      set_focus(zone, guid, 100.0)

      assert Rules.kind(@instance_test_world) == :expedition
      assert die(zone, guid).flags == Death.flag(:holocrypt) + Death.flag(:exit_instance)
      Instance.resurrect(zone, guid, Death.flag(:holocrypt))

      assert_revived_focus(zone, guid, 100.0, 420.0)
      assert {:ok, %{position: ^position}} = Instance.get_entity(zone, guid)
      refute_receive {:teleport_to, _}
    end

    test "Holo-Crypt (the start) and Exit Instance, no Wake Here" do
      rules(:gentle, %{countdown_ms: 0})

      zone =
        start_zone(
          world_id: @protogames_academy,
          instance_id: 800_000 + System.unique_integer([:positive]),
          instance: %{kind: :dungeon, difficulty: 0, owner: {:solo, 1}}
        )

      guid = enter(zone, connection(), position: {-24_400.0, -974.0, -28_977.0}, character: [level: 10])
      collect_packets(300)

      s = die(zone, guid)
      assert s.flags == Death.flag(:holocrypt) + Death.flag(:exit_instance)
      assert s.cost == 0

      Instance.resurrect(zone, guid, Death.flag(:wake_here))
      assert show(await_packet(:server_resurrection_show)).flags == s.flags

      Instance.resurrect(zone, guid, Death.flag(:holocrypt))
      assert_receive {:teleport_to, %{source: :holocrypt, world_id: @protogames_academy}}, 2_000
    end

    # GitHub #3124: a death near Trogun led back to the start of the dungeon.
    test "after Slavemaster Drokk is defeated the Holo-Crypt is his room, before that the start (Ruins of Kel Voreth)" do
      rules(:gentle, %{countdown_ms: 0})
      [event, drokk] = [161, 446]

      zone = checkpoint_zone(@kel_voreth, :dungeon)
      act = fn actions -> Instance.scripts(zone, {:signal_maps, :act, actions}) end
      # The forges' entrance, nearer to Drokk's room (214 m) than to the start (825 m).
      arrive = &enter_unhurt(zone, &1, {457.0, -858.9, 815.0})

      first = arrive.(9_460_001)
      act.([{:public_event, :start, event}])
      assert eventually(fn -> is_integer(objective(zone, first, drokk)) end, 5_000)
      assert wake_at(zone, first) == {116.54, -873.84, 64.87}

      second = arrive.(9_460_002)

      act.([
        {:public_event, :activate, event, drokk},
        {:public_event, :advance, event, drokk, 1}
      ])

      assert eventually(fn -> objective(zone, second, drokk) == 2 end, 5_000)
      assert wake_at(zone, second) == {596.36, -882.84, 976.53}
    end

    # The dungeon's event is over with Trogun, who falls 812 m from the start.
    test "after the last boss the defeated bosses still count (Ruins of Kel Voreth)" do
      rules(:gentle, %{countdown_ms: 0})
      [event, trogun] = [161, 449]
      zone = checkpoint_zone(@kel_voreth, :dungeon)
      guid = enter_unhurt(zone, 9_460_003, {-20.0, -736.4, 980.0})

      finish_event(zone, guid, event, trogun)
      assert wake_at(zone, guid) == {-24.77, -736.46, 990.32}
    end

    # An adventure is a chain of events: the places of one that is over do not count in the next.
    test "in an adventure a finished event's bosses do not count (Crimelords of Whitevale)" do
      rules(:gentle, %{countdown_ms: 0})
      [event, bragg] = [289, 1376]
      zone = checkpoint_zone(@crimelords, :adventure)
      guid = enter_unhurt(zone, 9_460_004, {4_185.0, -942.3, -845.0})

      finish_event(zone, guid, event, bragg)
      assert wake_at(zone, guid) == {4_710.06, -938.72, -187.98}
    end

    test "the Holo-Crypt restores Focus only after the same-instance group fight ends" do
      alias BezgelorWorld.Group.Manager

      rules(:gentle, %{countdown_ms: 0, force_rez_ms: 300})
      start = {-24_400.0, -974.0, -28_977.0}

      zone =
        start_zone(
          world_id: @protogames_academy,
          instance_id: 800_000 + System.unique_integer([:positive]),
          instance: %{kind: :dungeon, difficulty: 0, owner: {:solo, 1}}
        )

      [dead_id, fighter_id] = [9_450_001, 9_450_002]

      dead =
        enter(zone, connection(), id: dead_id, position: start, character: [level: 10, class: 4])

      fighter = enter(zone, connection(), id: fighter_id, position: start, character: [level: 10])
      Manager.sync()
      {:ok, group} = Manager.form_group([dead_id, fighter_id], dead_id)

      on_exit(fn ->
        for cid <- [dead_id, fighter_id] do
          Manager.leave_group(cid, group)
          Manager.player_offline(cid)
        end

        Manager.sync()
      end)

      # The other member fights a creature of the instance.
      {:ok, creature} = Instance.spawn_creature(zone, 1, {-24_410.0, -974.0, -28_977.0})
      damage(zone, creature, fighter, 1)
      collect_packets(300)

      set_focus(zone, dead, 100.0)
      assert die(zone, dead).force_ms in 200..300
      Instance.resurrect(zone, dead, Death.flag(:holocrypt))
      assert await_dead_show().flags == Death.flag(:holocrypt) + Death.flag(:exit_instance)

      # The initial auto-release also passes without waking or restoring Focus.
      refute_receive {:teleport_to, _}, 600
      assert health(zone, dead) == 0

      info = :sys.get_state(zone_server(zone)).player_info[dead]
      assert Vital.value(info, Vital.focus()) == 100.0

      # Do not reselect Holo-Crypt. The timer retries after five seconds.
      damage(zone, creature, fighter, 10_000_000)
      assert_receive {:teleport_to, %{source: :holocrypt, world_id: @protogames_academy}}, 7_000
      assert_revived_focus(zone, dead, 100.0, 420.0)
    end
  end

  describe "revival by world kind without a PvP match" do
    for {kind, world} <- [{:pvp, @walatiki}, {:warplot, @warplots_map}] do
      test "Wake Here fills Focus and sends the update in a #{kind} world" do
        {kind, world} = unquote({kind, world})
        rules(:gentle, %{countdown_ms: 0, cost: 0, force_rez_ms: 0})
        zone = start_zone(world_id: world)
        guid = enter(zone, connection(), character: [class: 4])
        collect_packets(200)
        set_focus(zone, guid, 100.0)

        assert Rules.kind(world) == kind
        refute PvpHooks.pvp?(:sys.get_state(zone_server(zone)))
        assert Bitwise.band(die(zone, guid).flags, Death.flag(:wake_here)) != 0
        Instance.resurrect(zone, guid, Death.flag(:wake_here))

        assert_revived_focus(zone, guid, 100.0, 840.0)
      end
    end
  end

  describe "another player's resurrection" do
    for {before, expected} <- [{100.0, 420.0}, {700.0, 700.0}] do
      test "accepting a Medic's Resuscitate brings a player with #{before} Focus back with #{expected}" do
        {before, expected} = unquote({before, expected})
        rules(:gentle, %{countdown_ms: 0})
        zone = open_world()
        dead = enter(zone, connection(), character: [level: @level, class: 4])
        collect_packets(200)
        set_focus(zone, dead, before)
        die(zone, dead)

        # A Medic five units away targets the body and resurrects it: Resuscitate (30330, 8 s cast),
        # whose Resurrect effect (0x10) offers 25% health.
        medic_conn = connection()
        medic = enter(zone, medic_conn, id: 7_702, position: {5.0, 0.0, 0.0}, character: [level: @level, class: 4])
        Instance.set_target(zone, medic, dead)
        Instance.resurrect_other(zone, medic)

        request = await_packet(:server_resurrect_request, 12_000)
        assert <<^medic::little-32, _::binary>> = request
        <<flags::8, second::8>> = await_packet(:server_resurrection_update)
        assert flags == Death.flag(:wake_here) + Death.flag(:holocrypt) + Death.flag(:caster)
        assert Bitwise.band(second, 1) == 1

        Instance.resurrect(zone, dead, Death.flag(:caster))
        assert_receive {:sent, :server_resurrection_show, alive, :ok}, 2_000
        assert show(alive).dead == 0
        assert_revived_focus(zone, dead, before, expected)
        # A quarter of max health; a regeneration tick may land before the read.
        quarter = round(max_health(zone, dead) * 0.25)
        assert health(zone, dead) in quarter..(quarter + div(max_health(zone, dead), 50))
        # It wakes where it lies: no teleport, and so no voice line of one (`BezgelorProtocol.ArrivalVoice`).
        refute_received {:teleport_to, _}
      end
    end
  end
end
