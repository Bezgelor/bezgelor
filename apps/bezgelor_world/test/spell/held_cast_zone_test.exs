defmodule BezgelorWorld.Spell.HeldCastZoneTest do
  @moduledoc """
  A held ability key through a zone. The client sends ClientCastSpellContinuous once
  when the key goes down and once when it comes up; the zone repeats the press in
  between (`Zone.Instance`, `:held_cast`), so the ability is cast again as soon as it
  can be. A tap casts once.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.Handler.CastSpellHandler
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{Duels, Instance}

  # Relentless Strikes (RapidTap: each press is the next tap, a global cooldown apart).
  @relentless_strikes 18_309
  # Kick (an instant with a 20 s cooldown).
  @kick 38_017
  # [PMOUNT] Summon Spell - Ground Mount - Equivar: 1.5 s cast.
  @equivar 2823

  setup do
    {zone, _world_id} = start_zone()
    guid = enter_player(zone, 81, class: 1, level: 10)
    collect(300)
    {:ok, zone: zone, guid: guid}
  end

  @request %{spell4_base_id: @relentless_strikes, tier: 1, target_id: 0, client_cast_id: 0, queue_window: true}

  # The key goes down (a ClientCastSpellContinuous press, `CastSpellHandler`).
  defp key_down(zone, guid), do: Instance.cast_spell(zone, guid, Map.put(@request, :hold, true))
  defp key_up(zone, guid), do: Instance.release_spell(zone, guid, @relentless_strikes)

  defp starts(packets), do: Enum.count(packets, &match?({:server_spell_start, _}, &1))

  # The Spell4Bases of the casts started (ServerSpellStart: uint32 unique id, then the
  # Spell4 id in 18 bits).
  defp started_bases(packets) do
    for {:server_spell_start, data} <- packets do
      {:ok, _id, reader} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, _reader} = PacketReader.read_bits(reader, 18)
      with {:ok, spell4} <- Store.get(:spells, spell4_id), do: Map.get(spell4, :base_spell_id)
    end
  end

  defp held(zone, guid), do: get_in(zone_state(zone).player_info, [guid, :held_cast])
  defp held_bases(zone, guid), do: Enum.map((held(zone, guid) || %{keys: []}).keys, & &1.spell4_base_id)
  defp refusals(packets), do: Enum.count(packets, &match?({:server_spell_cast_result, _}, &1))

  # Until a press is queued: the last 500 ms of the global cooldown.
  defp wait_for_queue_window(zone, guid) do
    left = Caster.global_cooldown_until(player_info(zone, guid).caster) - System.monotonic_time(:millisecond)
    Process.sleep(max(left - 400, 0))
  end

  # The ServerSpellStart count of one press (the spell and the spell it proxies).
  defp one_press(zone, guid) do
    Instance.cast_spell(zone, guid, @request)
    n = starts(collect(2_500))
    assert n > 0
    n
  end

  test "a tap casts once", %{zone: zone, guid: guid} do
    one = one_press(zone, guid)

    key_down(zone, guid)
    Process.sleep(60)
    key_up(zone, guid)

    packets = collect(2_500)
    assert starts(packets) == one
    assert refusals(packets) == 0
  end

  # Relentless Strikes' global cooldown is 750 ms: a tap at its start used to fire as it ended.
  test "a tap at the start of the global cooldown casts nothing more, one near its end does", %{zone: zone, guid: guid} do
    one = one_press(zone, guid)

    Instance.cast_spell(zone, guid, @request)
    key_down(zone, guid)
    key_up(zone, guid)
    packets = collect(2_500)
    assert starts(packets) == one
    assert refusals(packets) == 0

    Instance.cast_spell(zone, guid, @request)
    wait_for_queue_window(zone, guid)
    key_down(zone, guid)
    key_up(zone, guid)
    assert starts(collect(2_500)) == 2 * one
  end

  test "a key held from the start of the global cooldown casts as it ends", %{zone: zone, guid: guid} do
    one = one_press(zone, guid)

    Instance.cast_spell(zone, guid, @request)
    key_down(zone, guid)
    packets = collect(1_100)
    key_up(zone, guid)
    # (and the spell the second one proxies)
    packets = packets ++ collect(1_000)
    assert starts(packets) >= 2 * one
    assert refusals(packets) == 0
  end

  test "a held key casts again and again until it is released", %{zone: zone, guid: guid} do
    one = one_press(zone, guid)

    key_down(zone, guid)
    held = collect(3_000)
    assert starts(held) >= 3 * one
    assert refusals(held) == 0

    key_up(zone, guid)
    # Whatever was already under way ends; nothing new starts after the release.
    collect(300)
    assert starts(collect(2_000)) == 0
  end

  # The client keeps a list of held keys (0x1403bd3d0) and sends each one's press and release.
  test "a second held key repeats until its release, then the first goes on", %{zone: zone, guid: guid} do
    one_press(zone, guid)

    key_down(zone, guid)
    collect(600)
    Instance.cast_spell(zone, guid, %{@request | spell4_base_id: @kick} |> Map.put(:hold, true))

    # Kick casts once; its repeats meet its cooldown and say nothing; Relentless Strikes waits.
    packets = collect(1_500)
    assert @kick in started_bases(packets)
    assert refusals(packets) == 0
    refute @relentless_strikes in started_bases(packets)
    assert held_bases(zone, guid) == [@kick, @relentless_strikes]

    # Kick's key comes up while Relentless Strikes' is still down: it goes on.
    Instance.release_spell(zone, guid, @kick)
    assert @relentless_strikes in started_bases(collect(2_000))
    assert held_bases(zone, guid) == [@relentless_strikes]

    key_up(zone, guid)
    assert held(zone, guid) == nil
    collect(300)
    assert starts(collect(1_500)) == 0
  end

  test "turning the hold option off lets go of the key", %{zone: zone, guid: guid} do
    one_press(zone, guid)

    key_down(zone, guid)
    assert starts(collect(1_500)) > 0

    # ClientOptions turning a casting option the hold needs off: the client sends no release.
    Instance.end_held_casts(zone, guid)
    assert held(zone, guid) == nil
    collect(300)
    assert starts(collect(2_000)) == 0
  end

  describe "ChargeRelease cancellation" do
    @charged_shot 20_684
    @charge_root 34_718
    @slinger_id 82

    defp zone_server({id, instance}), do: Instance.via_tuple(id, instance)
    defp player_info(zone, guid), do: zone_state(zone).player_info[guid]

    defp start_charge(zone, guid) do
      request = %{@request | spell4_base_id: @charged_shot} |> Map.put(:hold, true)
      Instance.cast_spell(zone, guid, request)
      assert %{cast_id: cast_id} = player_info(zone, guid).caster.thresholds[@charge_root]
      # (its key charges it: the zone does not press it again)
      refute @charged_shot in held_bases(zone, guid)

      # Stop a charge after its initial execution, when only the held window and Fluff remain.
      eventually(fn -> @charge_root in auras(zone, guid) end, 2_000, "charge Fluff never landed")
      refute Map.has_key?(player_info(zone, guid).caster.pending, cast_id)
      cast_id
    end

    # Deliver an expired timer without waiting all 8.2 s. On a regression,
    # make the surviving window due so the actual zone timer path can fire it.
    defp expire_charge_now(zone, guid) do
      server = zone_server(zone)

      :sys.replace_state(server, fn state ->
        case get_in(state.player_info, [guid, :caster, Access.key(:thresholds), @charge_root]) do
          %{opened_at: opened_at, expires_at: expires_at} ->
            now = System.monotonic_time(:millisecond)

            update_in(state.player_info[guid].caster.thresholds[@charge_root], fn window ->
              %{window | opened_at: now - (expires_at - opened_at), expires_at: now}
            end)

          nil ->
            state
        end
      end)

      send(GenServer.whereis(server), {:spell_threshold, guid, @charge_root})
      zone_state(zone)
    end

    defp assert_charge_ended(zone, guid, cast_id, result, cooldown? \\ false) do
      assert_receive {:sent, @slinger_id, :server_spell_threshold_clear, _}, 2_000

      assert_receive {:sent, @slinger_id, :server_spell_interrupted1,
                      <<^cast_id::little-32, _::bits>> = data},
                     2_000

      {:ok, ^cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
      assert {:ok, ^result, _reader} = PacketReader.read_bits(reader, 9)
      caster = player_info(zone, guid).caster
      refute Map.has_key?(caster.thresholds, @charge_root)
      refute Map.has_key?(caster.finishing, cast_id)
      # A cancelled charge costs no cooldown, one that a foe interrupted does (#2868).
      assert Map.has_key?(caster.cooldowns, @charge_root) == cooldown?
      refute @charged_shot in held_bases(zone, guid)
      refute @charge_root in auras(zone, guid)
    end

    defp assert_no_charge_stage do
      for {:server_spell_start, payload} <- collect(100, @slinger_id) do
        {:ok, _id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
        {:ok, spell4_id, _reader} = PacketReader.read_bits(reader, 18)
        refute spell4_id in [34_720, 34_722, 36_691]
      end
    end

    test "stop-cast closes the matching window after initial execution", %{zone: zone} do
      guid = enter_player(zone, @slinger_id, class: 7, level: 10)
      cast_id = start_charge(zone, guid)

      Instance.stop_cast(zone, guid, cast_id + 1)
      assert %{cast_id: ^cast_id} = player_info(zone, guid).caster.thresholds[@charge_root]

      Instance.stop_cast(zone, guid, cast_id)
      assert_charge_ended(zone, guid, cast_id, 0x06)
      Instance.release_spell(zone, guid, @charged_shot)
      expire_charge_now(zone, guid)
      assert_no_charge_stage()
    end

    test "a foe's knockdown closes the held window, removes its Fluff and starts the cooldown", %{
      zone: zone,
      guid: warrior
    } do
      position = ahead(player(zone, warrior).position, 0.0, 3.0)
      guid = enter_player(zone, @slinger_id, class: 7, level: 10, position: position)

      # Eliminate Kick's chance to be deflected. It can only hit the other player in a duel.
      :sys.replace_state(zone_server(zone), fn state ->
        update_in(state.player_info[guid].properties, &Map.merge(&1, %{33 => 0.0, 101 => 0.0}))
      end)

      Instance.set_target(zone, warrior, guid)
      Instance.duel(zone, warrior, :initiate)
      assert_receive {:sent, @slinger_id, :server_duel_challenge, _}, 2_000
      Instance.duel(zone, guid, :accept)
      assert_receive {:sent, @slinger_id, :server_duel_countdown, _}, 2_000
      duel = Duels.duel_of(zone_state(zone).duels, warrior)
      send(GenServer.whereis(zone_server(zone)), {:duel_timer, duel.id, :countdown})
      assert_receive {:sent, @slinger_id, :server_duel_start, _}, 2_000

      cast_id = start_charge(zone, guid)
      cast(zone, warrior, @kick, guid)

      eventually(
        fn -> Enum.any?(Instance.spell_state(zone, guid).auras, &(&1[:cc_state] == 8)) end,
        2_000,
        "Kick never knocked down the caster"
      )

      assert_charge_ended(zone, guid, cast_id, 0x101, true)
    end

    for revive_before_expiry? <- [true, false] do
      when_revived = if revive_before_expiry?, do: "before", else: "after"

      test "death cancels the charge when revived #{when_revived} its expiry", %{zone: zone} do
        guid = enter_player(zone, @slinger_id, class: 7, level: 10)
        cast_id = start_charge(zone, guid)

        assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
        assert player_info(zone, guid).ghost

        if unquote(revive_before_expiry?) do
          assert {:ok, :revived} = Instance.death_admin(zone, guid, :revive)
          expire_charge_now(zone, guid)
        else
          expire_charge_now(zone, guid)
          assert {:ok, :revived} = Instance.death_admin(zone, guid, :revive)
          Instance.release_spell(zone, guid, @charged_shot)
          expire_charge_now(zone, guid)
        end

        assert_charge_ended(zone, guid, cast_id, 0x39)
        assert held(zone, guid) == nil
        assert_no_charge_stage()
      end
    end

    test "zone departure discards the charge instead of transferring it", %{zone: zone} do
      guid = enter_player(zone, @slinger_id, class: 7, level: 10)
      start_charge(zone, guid)
      %{character: character, connection: connection} = player_info(zone, guid)
      {destination, _} = start_zone()

      assert {:ok, entity, cooldowns} = Instance.transfer_out(zone, guid)
      assert :ok = Instance.enter(destination, entity, character, connection, cooldowns)
      expire_charge_now(zone, guid)
      assert player_info(zone, guid) == nil

      Instance.release_spell(destination, guid, @charged_shot)
      expire_charge_now(destination, guid)
      assert player_info(destination, guid).caster.thresholds == %{}
      assert held(destination, guid) == nil
      refute @charge_root in auras(destination, guid)
      assert_no_charge_stage()
    end
  end

  describe "Charged Shot's key, by the client's casting options" do
    # Flag 0x8: "press and hold a key rather than double-tapping"; 0x2: "continuously cast".
    @options [
      {"both off", 0x0, :single},
      {"press and hold on", 0x8, :single},
      {"both on", 0xA, :continuous}
    ]

    defp session({world_id, instance_id}, guid, options) do
      %{
        session_data: %{
          world_id: world_id,
          instance_id: instance_id,
          entity_guid: guid,
          abilities: [@charged_shot],
          options: %{0 => options}
        }
      }
    end

    # What the client sends as the key goes down and up (both off: per tap), as its handler gets it.
    defp send_key(session, :single, id, _down?),
      do: CastSpellHandler.handle_cast_packet(:client_cast_spell, <<id::little-32, 0::16, 0::32, 1>>, session)

    defp send_key(session, :continuous, _id, down?) do
      bit = if down?, do: 1, else: 0
      CastSpellHandler.handle_cast_packet(:client_cast_spell_continuous, <<0::16, 0::32, bit>>, session)
    end

    defp goes(packets), do: Enum.count(packets, &match?({:server_spell_go, _}, &1))

    defp charging?(zone, guid),
      do: Map.has_key?(player_info(zone, guid).caster.thresholds, @charge_root)

    for {name, options, packets} <- @options do
      test "#{name}: it charges, and the second packet fires it", %{zone: zone} do
        guid = enter_player(zone, @slinger_id, class: 7, level: 10)
        session = session(zone, guid, unquote(options))

        send_key(session, unquote(packets), 11, true)
        assert charging?(zone, guid)
        collect(1_200, @slinger_id)
        assert %{index: 1} = player_info(zone, guid).caster.thresholds[@charge_root]

        send_key(session, unquote(packets), 12, false)
        refute charging?(zone, guid)
        assert goes(collect(500, @slinger_id)) > 0
        assert Map.has_key?(player_info(zone, guid).caster.cooldowns, @charge_root)
      end
    end

    # A player's report: two taps in about 0.1 s fired the first shot, then left the second charging
    # to full with the key up.
    for {name, options, packets} <- tl(@options) do
      test "#{name}: a double tap, the second near the end of the global cooldown, fires two shots and leaves none charging", %{zone: zone} do
        guid = enter_player(zone, @slinger_id, class: 7, level: 10)
        session = session(zone, guid, unquote(options))
        collect(300, @slinger_id)

        for {id, down?} <- [{11, true}, {12, false}, {13, true}, {14, false}] do
          if id == 13, do: wait_for_queue_window(zone, guid)
          send_key(session, unquote(packets), id, down?)
          Process.sleep(35)
        end

        assert map_size(player_info(zone, guid).caster.queued) == 1, "the second tap is not queued"
        ops = for {op, _} <- collect(2_000, @slinger_id), do: op
        assert Enum.count(ops, &(&1 == :server_spell_threshold_start)) == 2
        refute :server_spell_threshold_update in ops
        refute charging?(zone, guid)
        assert player_info(zone, guid).caster.queued == %{}
      end
    end

    for {name, options, packets} <- tl(@options) do
      test "#{name}: a fast double tap fires one shot, the second tap being too early to queue", %{zone: zone} do
        guid = enter_player(zone, @slinger_id, class: 7, level: 10)
        session = session(zone, guid, unquote(options))
        collect(300, @slinger_id)

        for {id, down?} <- [{11, true}, {12, false}, {13, true}, {14, false}] do
          send_key(session, unquote(packets), id, down?)
          Process.sleep(35)
        end

        assert player_info(zone, guid).caster.queued == %{}
        ops = for {op, _} <- collect(2_000, @slinger_id), do: op
        assert Enum.count(ops, &(&1 == :server_spell_threshold_start)) == 1
        refute charging?(zone, guid)
      end
    end

    for {name, options, packets} <- tl(@options) do
      test "#{name}: a tap during the global cooldown fires as it ends", %{zone: zone} do
        guid = enter_player(zone, @slinger_id, class: 7, level: 10)
        session = session(zone, guid, unquote(options))
        Instance.cast_spell(zone, guid, %{@request | spell4_base_id: 27_638})
        wait_for_queue_window(zone, guid)

        send_key(session, unquote(packets), 11, true)
        send_key(session, unquote(packets), 12, false)
        assert map_size(player_info(zone, guid).caster.queued) == 1

        # The release came before the charge began: it opens and fires at once, and is not left charging.
        ops = for {op, _} <- collect(1_500, @slinger_id), do: op
        opened = Enum.find_index(ops, &(&1 == :server_spell_threshold_start))
        assert opened, "the queued tap never fired"
        assert :server_spell_threshold_clear in Enum.drop(ops, opened)
        assert player_info(zone, guid).caster.queued == %{}
        refute charging?(zone, guid)
      end
    end
  end

  # Augmented Blade (Warrior): a press turns it on, the next one off (its 1 s cooldown apart).
  @augmented_blade 30_896
  # Its buff (the Proxy the "on" press casts; the "off" press's SpellForceRemove takes it).
  @augmented_blade_buff 79_753

  defp auras(zone, guid),
    do: Enum.map(Instance.spell_state(zone, guid)[:auras] || [], & &1.spell4_id)

  # Kinetic Energy (vital 6, Resource1): Augmented Blade costs some to turn on.
  defp kinetic_energy(zone, guid, amount) do
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
      update_in(state.player_info[guid][:vitals], &Map.put(&1 || %{}, 6, amount))
    end)
  end

  test "a held toggle key turns the ability on once and leaves it on", %{zone: zone, guid: guid} do
    kinetic_energy(zone, guid, 1_000.0)
    blade = %{@request | spell4_base_id: @augmented_blade}
    Instance.cast_spell(zone, guid, Map.put(blade, :hold, true))

    # Held for 2.5 s, past the cooldown twice over: it stays on.
    packets = collect(2_500)
    assert @augmented_blade_buff in auras(zone, guid)
    assert Enum.count(started_bases(packets), &(&1 == @augmented_blade)) == 1
    assert held_bases(zone, guid) == []

    Instance.release_spell(zone, guid, @augmented_blade)
    collect(1_500)
    assert @augmented_blade_buff in auras(zone, guid)

    # A second press turns it off, as before.
    Instance.cast_spell(zone, guid, blade)
    collect(1_000)
    refute @augmented_blade_buff in auras(zone, guid)
  end

  # Every toggle among the class abilities (SpellLevel and the classes' active innates):
  # Augmented Blade, Power Link, Spell Surge and the three Stealths.
  @toggles [30_896, 35_146, 31_213, 30_075, 30_076, 23_164]

  test "the class abilities that are toggles, at every tier, and nothing else" do
    spell4s =
      for class <- 1..7,
          {:ok, entry} <- [Store.get_class(class)],
          id <-
            Enum.map(Store.get_class_spell_levels(class), & &1.spell4Id) ++
              for(
                k <- [
                  :spell4IdInnateAbilityActive00,
                  :spell4IdInnateAbilityActive01,
                  :spell4IdInnateAbilityActive02
                ],
                do: Map.get(entry, k, 0)
              ),
          id > 0,
          {:ok, spell4} <- [Store.get(:spells, id)],
          do: spell4

    bases = spell4s |> Enum.map(& &1.base_spell_id) |> Enum.uniq()
    assert length(bases) > 100

    toggles =
      for base <- bases,
          tier <- 1..9,
          {:ok, _} <- [Store.get_spell4_for_tier(base, tier)],
          uniq: true do
        {base, BezgelorWorld.Spell.Caster.toggle?(%{spell4_base_id: base, tier: tier})}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    # A toggle is one at all its tiers.
    assert Enum.all?(toggles, fn {_base, answers} -> Enum.uniq(answers) |> length() == 1 end)
    assert Enum.sort(for {base, [true | _]} <- toggles, do: base) == Enum.sort(@toggles)
  end

  test "no toggle's held key is repeated", %{zone: zone, guid: guid} do
    for base <- @toggles do
      Instance.cast_spell(zone, guid, %{@request | spell4_base_id: base} |> Map.put(:hold, true))
      assert held_bases(zone, guid) == [], "#{base} is held"
    end

    # A held key of another ability still is.
    key_down(zone, guid)
    assert held_bases(zone, guid) == [@relentless_strikes]
    key_up(zone, guid)
  end

  test "a held key waits for the mount's cast and ends when the player rides", %{zone: zone, guid: guid} do
    one_press(zone, guid)

    key_down(zone, guid)
    collect(400)
    # The mount's button (ClientCastSpell): its 1.5 s cast is not cut short by the repeats.
    Instance.cast_spell(zone, guid, %{spell4_id: @equivar, target_id: 0, client_cast_id: 7})

    eventually(fn -> get_in(zone_state(zone).player_info, [guid, :mount]) end, 4_000, "not mounted")
    collect(300)
    assert held(zone, guid) == nil
    # Nothing is cast from the saddle, and the player stays mounted.
    assert starts(collect(1_500)) == 0
    assert get_in(zone_state(zone).player_info, [guid, :mount])
  end

  # Flak Cannon (Engineer): the press (Spell4Base 25623, 41426) is instant and proxies its
  # channel (41090: 2500 ms, a pulse every 500 ms); the press's global cooldown is 1250 ms.
  @flak_cannon 25_623
  @flak_channel 41_090

  defp flak_channels(zone, guid) do
    caster = get_in(zone_state(zone).player_info, [guid, :caster])
    Enum.count(caster.pending, fn {_id, cast} -> cast.spell4.id == @flak_channel end)
  end

  # #1568, #1506: each repeat after the global cooldown started a second channel beside the first.
  test "a held Flak Cannon key runs one channel at a time", %{zone: zone} do
    engineer = enter_player(zone, 82, class: 2, level: 10)
    collect(300)

    Instance.cast_spell(
      zone,
      engineer,
      %{@request | spell4_base_id: @flak_cannon} |> Map.put(:hold, true)
    )

    # Two and a half channels' time, looked at every 100 ms.
    counts =
      for _ <- 1..60 do
        Process.sleep(100)
        flak_channels(zone, engineer)
      end

    Instance.release_spell(zone, engineer, @flak_cannon)
    assert Enum.max(counts) == 1, inspect(counts)
    # The key went on casting: a channel ran again after the first.
    assert Enum.count(Enum.chunk_by(counts, &(&1 > 0)), &(hd(&1) > 0)) >= 2, inspect(counts)
  end

  # The sprint key (Zone.Mobility's state.key): down after a press, up after letting go.
  defp sprint_key_down?(zone, guid),
    do: get_in(zone_state(zone).player_info, [guid, :mobility, :key]) == true

  test "letting go of the held keys clears the sprint key", %{zone: zone, guid: guid} do
    Instance.mobility(zone, guid, {:move_speed, 1})
    Instance.mobility(zone, guid, {:sprint, true})
    assert sprint_key_down?(zone, guid)

    Instance.end_held_casts(zone, guid)
    refute sprint_key_down?(zone, guid)
  end

  test "a death clears the sprint key", %{zone: zone, guid: guid} do
    Instance.mobility(zone, guid, {:move_speed, 1})
    Instance.mobility(zone, guid, {:sprint, true})
    assert sprint_key_down?(zone, guid)

    assert {:ok, _} = Instance.death_admin(zone, guid, :kill)
    refute sprint_key_down?(zone, guid)
  end
end
