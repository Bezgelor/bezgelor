defmodule BezgelorWorld.E2E.ClassAbilitiesTest do
  @moduledoc """
  Every class over the wire with `BezgelorWorld.TestClient`: a level 6
  Warrior, Engineer, Esper, Medic, Stalker and Spellslinger log in, enter Northern
  Wilds and cast every ability they know from SpellLevel (levels 1-6) at a
  yeti, with full resources (`!character resource`). Every packet the server
  sends is checked by the real client's parser; each ability must start
  (ServerSpellStart). ChargeRelease spells are pressed, held and released.

  The outcome of each cast is printed (`mix test ... --include database`) for
  the research notes. The Esper's and Engineer's abilities with several
  Spell4Telegraph rows hit the yeti once per execution, not once per row
  (`BezgelorWorld.Spell.TelegraphRows`, #286).
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{AbilityPackets, PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{CombatCase, TestClient, TestHelpers}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @position {4150.8, -724.1, -5382.8}
  @yetis [11945, 11948, 51126]

  # Resources to top up before each cast: Resource1 (Kinetic Energy, Psi
  # Points, Volatility, Actuators), Suit Power (8), Spell Power (9), Focus
  # (15), each clamped to the class's maximum. Resource1 fills completely:
  # Rampage needs 250 Kinetic Energy, which +100 only reached when Relentless
  # Strikes had landed before it, so a deflected strike failed the run.
  @resources [{6, 1000}, {8, 100}, {9, 100}, {15, 1000}]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        # An ephemeral port: parallel test runs on one machine never collide.
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_class_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_class_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_class_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)
    # A knockdown of the yetis would refuse the player's next cast, and this module is about the player's abilities.
    TestHelpers.creatures_only_swing({426, 1})

    email = "e2eclass#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, account: account, email: email, session_key: session_key, realm: realm}
  end

  defp create(ctx, class) do
    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(ctx.account.id, %{
        realm_id: ctx.realm.id,
        name: "Klass#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: class,
        level: 6,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    character
  end

  defp log_in(ctx, character) do
    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      # Creatures moving send ServerEntityCommand faster than the oracle checks
      # them over a long session; they're oracle-tested on their own (Gate's
      # SetPosition included: spell_effects oracle test).
      |> TestClient.skip_oracle([:server_entity_command])
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 120_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 180_000)
    client
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  # ClientCastSpell: cast id u32, bag index u16, target u32, ButtonPressed bit.
  defp cast_packet(client_cast_id, bag_index, target, pressed?) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(client_cast_id)
    |> PacketWriter.write_uint16(bag_index)
    |> PacketWriter.write_uint32(target)
    |> PacketWriter.write_bits(if(pressed?, do: 1, else: 0), 1)
    |> PacketWriter.to_binary()
  end

  # The yeti closest to us, moved 4 units in front of the player and made
  # durable (it would die long before the last ability).
  defp yeti_in_front(character) do
    zone = {426, 1}
    player = BezgelorCore.EntityId.player(character.id)
    {:ok, entity} = BezgelorWorld.Zone.Instance.get_entity(zone, player)
    {x, y, z} = entity.position
    yaw = case entity.rotation do
      {yaw, _, _} when is_number(yaw) -> yaw
      _ -> 0.0
    end

    front = {x - :math.sin(yaw) * 4.0, y, z - :math.cos(yaw) * 4.0}

    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @position, 150.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis))

    :ok =
      BezgelorWorld.Zone.Instance.update_creature(zone, yeti.entity.guid, fn c ->
        %{
          c
          | entity: %{c.entity | position: front, health: 1_000_000, max_health: 1_000_000},
            ai: BezgelorCore.AI.new(front, wander_enabled: false)
        }
      end)

    yeti.entity.guid
  end

  # Abilities from SpellLevel (levels 1-6) as Spell4Base ids, with their bag
  # index (position in the ability list the server gave the client).
  defp class_abilities(character) do
    known = AbilityPackets.abilities(character)

    character.class
    |> Store.get_class_spell_levels()
    |> Enum.filter(&(&1.characterLevel <= 6 and &1.prerequisiteId == 0))
    |> Enum.flat_map(fn entry ->
      with {:ok, spell4} <- Store.get(:spells, entry.spell4Id),
           index when is_integer(index) <- Enum.find_index(known, &(&1 == spell4.base_spell_id)) do
        [{spell4.base_spell_id, spell4, index}]
      else
        _ -> []
      end
    end)
    |> Enum.uniq_by(&elem(&1, 0))
  end

  defp cast_result(payload) do
    reader = PacketReader.new(payload)
    {:ok, client_id, reader} = PacketReader.read_uint32(reader)
    {:ok, spell4, reader} = PacketReader.read_bits(reader, 18)
    {:ok, result, _} = PacketReader.read_bits(reader, 9)
    {client_id, spell4, result}
  end

  defp charge_release?(spell4), do: BezgelorWorld.Spell.CastMethod.of(spell4) == 7

  # Cast every ability; returns [{base, spell4_id, description, outcome, ops, hits}]: `hits` the
  # Spell4 ids of the damage and deflect combat-log entries from the player to the yeti.
  # A class that dies mid-run becomes a ghost, and a ghost's casts get no answer
  # (Zone.Instance.update_caster/3), so every later ability would time out after
  # 180 s (as in kit_auras_test). Before each cast the player wakes up if dead
  # and is back at full health.
  defp keep_alive(player) do
    zone = {426, 1}

    case BezgelorWorld.Zone.Instance.get_entity(zone, player) do
      {:ok, %{health: 0}} ->
        # ClientResurrectAccept 0x01: Wake Here.
        BezgelorWorld.Zone.Instance.resurrect(zone, player, 0x01)

        BezgelorWorld.TestHelpers.wait_until(
          fn -> match?({:ok, %{health: h}} when h > 0, BezgelorWorld.Zone.Instance.get_entity(zone, player)) end,
          5_000
        )

      _ ->
        :ok
    end

    :ok = BezgelorWorld.Zone.Instance.update_entity(zone, player, &%{&1 | health: &1.max_health})
  end

  defp prepare_cast(client, player, %{id: 46_690}, _index, _target, _n) do
    apply_cast_aura(player, 69_706)
    TestClient.clear(client)
  end

  defp prepare_cast(client, player, spell4, index, target, n) do
    case spell4.id do
      41_496 -> prepare_cast(client, player, spell4, index, target, n, 54_913)
      38_803 -> prepare_cast(client, player, spell4, index, target, n, 39_407)
      _ -> client
    end
  end

  defp prepare_cast(client, player, spell4, index, target, n, aura) do
    refused = n + 10_000

    client =
      TestClient.send_packet(
        client,
        :client_cast_spell,
        cast_packet(refused, index, target, true)
      )

    assert {client, {:rejected, [0x97]}} =
             await_cast(client, refused, spell4.id, now_ms() + 180_000)

    apply_cast_aura(player, aura)
    TestClient.clear(client)
  end

  # Focused tests cover earning readiness. Here the sweep supplies the self
  # aura without waiting on combat timing.
  defp apply_cast_aura(player, aura) do
    zone = {426, 1}

    Instance.cast_spell(zone, player, %{spell4_id: aura, target_id: player, user_initiated: false})

    TestHelpers.wait_until(fn ->
      Enum.any?(
        Map.values(CombatCase.zone_state(zone).player_info[player].auras),
        &(&1.spell4_id == aura)
      )
    end)
  end

  defp cast_all(client, character, target) do
    player = BezgelorCore.EntityId.player(character.id)

    character
    |> class_abilities()
    |> Enum.with_index(1)
    |> Enum.map_reduce(client, fn {{base, spell4, index}, n}, client ->
      keep_alive(BezgelorCore.EntityId.player(character.id))

      client =
        Enum.reduce(@resources, client, fn {vital, amount}, client ->
          chat(client, "!character resource #{vital} #{amount}")
        end)

      client = prepare_cast(client, player, spell4, index, target, n)
      client = TestClient.send_packet(client, :client_cast_spell, cast_packet(n, index, target, true))

      # The oracle checks every packet (creatures moving send many), so the
      # client lags the server: wait for this cast's own answer.
      {client, outcome} = await_cast(client, n, spell4.id, now_ms() + 180_000)

      {client, charged} =
        if outcome == :started and charge_release?(spell4) do
          {client, _} = TestClient.expect(client, :server_spell_threshold_start, 120_000)
          {client, _} = TestClient.expect(client, :server_spell_threshold_update, 120_000)

          {TestClient.send_packet(client, :client_cast_spell, cast_packet(n, index, target, false)),
           [:server_spell_threshold_start, :server_spell_threshold_update]}
        else
          {client, []}
        end

      # What follows from it (pulses, phases, proxies): 3.5 s of game time.
      Process.sleep(3_500)
      {client, packets} = TestClient.collect(client, 2_000)
      # `{:started, spell4_id}` for every ServerSpellStart (the cast's own, its proxies) and
      # for the ServerSpellConfirmCast of this press (the pressed spell itself, #393).
      # (The inbox holds everything since the last cast: await_cast/4 doesn't clear it.)
      # In arrival order, so the press's own confirmation comes before its proxies' starts.
      started =
        for packet <- packets,
            id <-
              (case packet do
                 {:server_spell_start, payload} -> [start_spell(payload)]
                 {:server_spell_confirm_cast, <<^n::little-32, _::binary>>} -> [spell4.id]
                 _ -> []
               end),
            do: {:started, id}
      ops = charged ++ Enum.map(packets, &elem(&1, 0)) ++ started
      # A direct hit's number rides in its ServerSpellGo (the client logs it from there, once); a deflect
      # and a damage tick have a ServerCombatLog entry.
      go_hits = for {^player, ^target, id, _amount} <- SpellPacketDecode.go_hits(packets, {player, spell4.id}), do: id
      logged = for {:server_combat_log, data} <- packets, {^player, ^target, id} <- [hit(data)], do: id
      hits = go_hits ++ logged
      {{base, spell4.id, spell4.description, outcome, ops, hits}, TestClient.clear(client)}
    end)
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  # A CombatLogDamage (type 3) or CombatLogDeflect (17) entry: {caster, target, spell4}.
  defp hit(data) do
    reader = PacketReader.new(data)

    with {:ok, type, reader} when type in [3, 17] <- PacketReader.read_bits(reader, 6),
         {:ok, reader} <- skip_to_cast_data(type, reader),
         {:ok, caster, reader} <- PacketReader.read_uint32(reader),
         {:ok, target, reader} <- PacketReader.read_uint32(reader),
         {:ok, spell4, _} <- PacketReader.read_bits(reader, 18) do
      {caster, target, spell4}
    else
      _ -> nil
    end
  end

  # Damage: six uint32 amounts and 14 bits of flags and types; deflect: the multi-hit bit.
  defp skip_to_cast_data(3, reader) do
    Enum.reduce_while(1..6, {:ok, reader}, fn _, {:ok, r} ->
      case PacketReader.read_uint32(r) do
        {:ok, _, r} -> {:cont, {:ok, r}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, r} -> with {:ok, _, r} <- PacketReader.read_bits(r, 14), do: {:ok, r}
      error -> error
    end
  end

  defp skip_to_cast_data(17, reader), do: with({:ok, _, r} <- PacketReader.read_bits(reader, 1), do: {:ok, r})

  defp hits_of(outcomes, base, spell4_id) do
    {_, _, _, _, _, hits} = Enum.find(outcomes, &(elem(&1, 0) == base))
    Enum.count(hits, &(&1 == spell4_id))
  end

  # Until a ServerSpellStart for `spell4_id` (uint32 cast id, then the Spell4
  # id in 18 bits), the ServerSpellConfirmCast of client cast `n` (the client's own
  # object for the press, #393) or a ServerSpellCastResult for client cast `n`.
  defp await_cast(client, n, spell4_id, deadline) do
    {client, packets} = TestClient.collect(client, 500)

    started? =
      Enum.any?(packets, fn
        {:server_spell_start, payload} -> start_spell(payload) == spell4_id
        {:server_spell_confirm_cast, <<client_cast_id::little-32, _::binary>>} -> client_cast_id == n
        _ -> false
      end)

    results =
      for {:server_spell_cast_result, payload} <- packets,
          {^n, _spell, result} <- [cast_result(payload)],
          do: result

    cond do
      started? -> {client, :started}
      results != [] -> {client, {:rejected, results}}
      now_ms() > deadline -> {client, {:rejected, :timeout}}
      true -> await_cast(client, n, spell4_id, deadline)
    end
  end

  defp start_spell(payload) do
    reader = PacketReader.new(payload)
    {:ok, _cast_id, reader} = PacketReader.read_uint32(reader)
    {:ok, spell4, _} = PacketReader.read_bits(reader, 18)
    spell4
  end

  defp report(class_name, outcomes) do
    IO.puts("\n#{class_name}:")

    for {base, id, description, outcome, ops, _hits} <- outcomes do
      extra =
        [:server_spell_go, :server_spell_finish, :server_spell_threshold_start, :server_spell_threshold_update,
         :server_spell_threshold_clear, :server_spell_ability_charges, :server_combat_log,
         :server_entity_stat_update_float, :server_player_health_update, :server_entity_command]
        |> Enum.map(fn op -> {op, Enum.count(ops, &(&1 == op))} end)
        |> Enum.reject(&(elem(&1, 1) == 0))
        |> Enum.map_join(" ", fn {op, n} -> "#{op |> Atom.to_string() |> String.replace("server_", "")}x#{n}" end)

      IO.puts("  #{base}/#{id} #{description}: #{inspect(outcome)} #{extra}")
    end
  end

  # ServerEntityStatUpdateFloat: unit 32 bits, stat 5 bits, value float32.
  defp stat_float(<<unit::little-32, rest::binary>>) do
    bits = :binary.decode_unsigned(rest, :little)
    <<value::float-32>> = <<Bitwise.band(Bitwise.bsr(bits, 5), 0xFFFF_FFFF)::32>>
    {unit, Bitwise.band(bits, 31), value}
  end

  # The next update of the player's float `stat`: {client, value}.
  defp await_stat(client, player, stat) do
    {client, payload} = TestClient.expect(client, :server_entity_stat_update_float)

    case stat_float(payload) do
      {^player, ^stat, value} -> {client, value}
      _ -> await_stat(client, player, stat)
    end
  end

  defp run_class(ctx, class, name) do
    character = create(ctx, class)
    client = log_in(ctx, character)
    {client, packets} = TestClient.collect(client, 1_500)
    initial = Enum.map(packets, &elem(&1, 0))
    client = TestClient.clear(client)

    # Sprint and dash (Zone.Mobility): every class enters with full Endurance
    # (Stat 2) and Dash (Stat 9), the resources the client checks itself.
    player = BezgelorCore.EntityId.player(character.id)
    entry = for {:server_entity_stat_update_float, payload} <- packets, do: stat_float(payload)
    assert {player, 2, 500.0} in entry
    assert {player, 9, 200.0} in entry

    target = yeti_in_front(character)
    {outcomes, client} = cast_all(client, character, target)
    report(name, outcomes)

    # A dash (ClientDash, forward) spends 100 Dash.
    dash = PacketWriter.new() |> PacketWriter.write_bits(1, 3) |> PacketWriter.to_binary()
    client = client |> TestClient.clear() |> TestClient.send_packet(:client_dash, dash)
    assert {_client, 100.0} = await_stat(client, player, 9)
    TestClient.close(client)

    for {_base, _id, description, outcome, _ops, _hits} <- outcomes,
        do: assert({description, :started} == {description, outcome})

    {initial, outcomes}
  end

  test "Warrior", ctx do
    {_initial, outcomes} = run_class(ctx, 1, "Warrior")
    # Leap (base 18359): the jump (43051, the client moves itself on its ServerSpellGo) and,
    # 700 ms later where it lands, the landing hit (43046), parented to the jump.
    {_, 32_128, _, _, ops, _} = Enum.find(outcomes, &(elem(&1, 0) == 18_359))
    started = for {:started, id} <- ops, do: id
    assert Enum.take(started, 3) == [32_128, 43_051, 43_046]
  end

  test "Engineer", ctx do
    {_initial, outcomes} = run_class(ctx, 2, "Engineer")
    # Electrocute channels: a ServerSpellGo per pulse and ServerSpellFinish.
    {_, _, _, _, ops, _} = Enum.find(outcomes, &(elem(&1, 0) == 25473))
    assert Enum.count(ops, &(&1 == :server_spell_go)) >= 4
    assert :server_spell_finish in ops
    # Telegraph rows (#286): Zap and Hyper Wave have a hidden row and decals (Hyper Wave two
    # preview decals): one hit each. Electrocute (a hidden row and a decal) hits once per pulse at most.
    assert hits_of(outcomes, 25635, 41438) == 1
    assert hits_of(outcomes, 25472, 41275) == 1
    assert hits_of(outcomes, 25473, 41276) <= Enum.count(ops, &(&1 == :server_spell_go))
  end

  test "Esper", ctx do
    {initial, outcomes} = run_class(ctx, 3, "Esper")
    # Focus (Stat 1) full on entry; Concentrated Blade's two charges.
    assert :server_entity_stat_update_float in initial
    assert :server_spell_ability_charges in initial
    {_, _, _, _, ops, _} = Enum.find(outcomes, &(elem(&1, 0) == 28756))
    assert :server_spell_ability_charges in ops
    # Telegraph rows (#286): Telekinetic Strike's three rows (a hidden row and two decals) hit once.
    assert hits_of(outcomes, 19102, 32893) == 1
  end

  test "Medic", ctx do
    {_initial, outcomes} = run_class(ctx, 4, "Medic")
    # Discharge channels.
    {_, _, _, _, ops, _} = Enum.find(outcomes, &(elem(&1, 0) == 38201))
    assert :server_spell_finish in ops
  end

  test "Stalker", ctx do
    {initial, _outcomes} = run_class(ctx, 5, "Stalker")
    # Suit Power full on entry; Punish's charges.
    assert :server_entity_stat_update_float in initial
    assert :server_spell_ability_charges in initial
  end

  test "Spellslinger", ctx do
    {_initial, outcomes} = run_class(ctx, 7, "Spellslinger")
    # Charged Shot: charge (Start, an Update after 1 s), release (Clear).
    {_, _, _, _, ops, _} = Enum.find(outcomes, &(elem(&1, 0) == 20684))
    assert :server_spell_threshold_start in ops
    assert :server_spell_threshold_update in ops
    assert :server_spell_threshold_clear in ops
    # Gate's blink, and 60 ms later its destination visuals (25190, a delayed Proxy).
    {_, _, _, _, ops, _} = Enum.find(outcomes, &(elem(&1, 0) == 20325))
    assert :server_entity_command in ops
    assert {:started, 25_190} in ops
  end
end
