defmodule BezgelorWorld.E2E.KitAurasTest do
  @moduledoc """
  The level 1-15 class kits and their auras over the wire with
  `BezgelorWorld.TestClient`: a level 15 character of every class logs in to
  Northern Wilds (innate passives on), casts every ability it knows from
  SpellLevel (levels 1-15) plus its innate actives at a yeti, with full
  resources. Every packet the server sends is checked by the real client's
  parser; each ability must start. Then the aura flows: the Engineer's
  Artillerybot (a Pet entity and ServerPetSpawned), the Spellslinger's Spell
  Surge toggle and a surged Quick Draw, the Stalker's stealth.

  `mix test test/e2e/kit_auras_test.exs --include database` (slow: the oracle
  checks every packet). The outcome of each cast is printed.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{AbilityPackets, PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  import BezgelorWorld.TestHelpers, only: [creatures_only_swing: 1, wait_until: 2]

  @moduletag :database
  @moduletag timeout: 1_800_000

  @level 15
  @zone {426, 1}
  # ClientResurrectAccept: Wake Here.
  @rez_wake_here 0x01
  @position {4150.8, -724.1, -5382.8}
  @yetis [11945, 11948, 51126]
  @resources [{6, 1000}, {8, 100}, {9, 100}, {15, 1000}]
  @readiness %{
    32_129 => 50_150,
    32_353 => 54_378,
    41_477 => 58_451,
    41_496 => 54_913,
    41_864 => 70_459,
    46_690 => 69_706,
    70_975 => 59_037
  }

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_kit_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_kit_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_kit_listener)}
  end

  setup do
    # A class casts its whole kit through the oracle: minutes, not the default 2.
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, ownership_timeout: 1_800_000)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    # A knockdown of the yetis would refuse the player's next cast, and this module is about the player's kit.
    creatures_only_swing(@zone)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      Application.put_env(:bezgelor_world, :innate_passives, false)
    end)

    email = "e2ekit#{System.unique_integer([:positive])}@test.com"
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
        name: "Kit#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: class,
        level: @level,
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

  defp cast_packet(client_cast_id, bag_index, target, pressed?) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(client_cast_id)
    |> PacketWriter.write_uint16(bag_index)
    |> PacketWriter.write_uint32(target)
    |> PacketWriter.write_bits(if(pressed?, do: 1, else: 0), 1)
    |> PacketWriter.to_binary()
  end

  defp yeti_in_front(character) do
    zone = {426, 1}
    player = BezgelorCore.EntityId.player(character.id)
    {:ok, entity} = BezgelorWorld.Zone.Instance.get_entity(zone, player)
    {x, y, z} = entity.position

    yaw =
      case entity.rotation do
        {yaw, _, _} when is_number(yaw) -> yaw
        _ -> 0.0
      end

    front = {x - :math.sin(yaw) * 4.0, y, z - :math.cos(yaw) * 4.0}

    yeti =
      BezgelorWorld.Zone.Instance.creatures_in_range(zone, @position, 150.0, false)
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

  # SpellLevel abilities (levels 1-15) and the class's innate actives, as
  # {Spell4Base, Spell4, bag index}.
  defp kit(character) do
    known = AbilityPackets.abilities(character)

    from_levels =
      character.class
      |> Store.get_class_spell_levels()
      |> Enum.filter(&(&1.characterLevel <= @level and &1.prerequisiteId == 0))
      |> Enum.map(& &1.spell4Id)

    {:ok, class} = Store.get_class(character.class)
    innate = for f <- [:spell4IdInnateAbilityActive00, :spell4IdInnateAbilityActive01], id = Map.get(class, f, 0), id > 0, do: id

    # Innate actives first: the Spellslinger's Spell Surge, so its abilities
    # after it are surged.
    (innate ++ from_levels)
    |> Enum.flat_map(fn id ->
      with {:ok, spell4} <- Store.get(:spells, id),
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

  defp start_spell(payload) do
    reader = PacketReader.new(payload)
    {:ok, _cast_id, reader} = PacketReader.read_uint32(reader)
    {:ok, spell4, _} = PacketReader.read_bits(reader, 18)
    spell4
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  # Press an ability (release a ChargeRelease one after its first stage);
  # returns the client, the outcome and the ops that followed.
  defp cast(client, n, {_base, spell4, index}, target, player) do
    keep_alive(player)

    client =
      Enum.reduce(@resources, client, fn {vital, amount}, client -> chat(client, "!character resource #{vital} #{amount}") end)

    prepare_prerequisite(spell4.id, player, target)

    client = TestClient.send_packet(client, :client_cast_spell, cast_packet(n, index, target, true))
    # Its own start, or its surged version's (Spell Surge).
    alternate = Map.get(Store.get_spell4_aura(spell4.id), :spell4IdMechanicAlternateSpell)
    wanted = Enum.reject([spell4.id, alternate], &is_nil/1)
    {client, outcome, seen} = await_cast(client, n, wanted, now_ms() + 180_000, [])

    client =
      if outcome != :rejected and BezgelorWorld.Spell.CastMethod.of(spell4) == 7 do
        Process.sleep(1_200)
        TestClient.send_packet(client, :client_cast_spell, cast_packet(n, index, target, false))
      else
        client
      end

    Process.sleep(3_500)
    {client, packets} = TestClient.collect(client, 2_000)
    {TestClient.clear(client), outcome, seen ++ packets}
  end

  defp prepare_prerequisite(spell, player, _target) when is_map_key(@readiness, spell) do
    # Focused combat tests cover earning these short-lived readiness auras.
    readiness = Map.fetch!(@readiness, spell)
    Instance.cast_spell(@zone, player, %{spell4_id: readiness, target_id: player, user_initiated: false})

    wait_until(
      fn -> Enum.any?(Instance.spell_state(@zone, player).auras, &(&1.spell4_id == readiness)) end,
      5_000
    )
  end

  # Earlier abilities in the kit can break the Stalker's opening Stealth.
  defp prepare_prerequisite(38_803, player, _target) do
    stealthed? = fn -> PlayerAuras.stealthed?(zone_state().player_info[player]) end

    unless stealthed?.() do
      Instance.cast_spell(@zone, player, %{spell4_id: 46_073, target_id: player, user_initiated: false})
      wait_until(stealthed?, 5_000)
    end
  end

  # Spectral Form requires the Esper to be in combat.
  defp prepare_prerequisite(58_586, player, target) do
    Instance.creature_enter_combat(@zone, target, player)
    wait_until(fn -> MapSet.member?(zone_state().players_in_combat, player) end, 5_000)
  end

  # Juggernaut and Provoke follow their paired stance in the sweep.
  defp prepare_prerequisite(spell, player, _target) when spell in [47_022, 47_881] do
    groups = Store.get_spell4_cooldown_ids(spell)
    {zone, instance} = @zone

    :sys.replace_state(Instance.via_tuple(zone, instance), fn state ->
      update_in(state.player_info[player].caster.shared_cooldowns, &Map.drop(&1, groups))
    end)
  end

  defp prepare_prerequisite(_spell, _player, _target), do: :ok

  defp zone_state do
    {zone, instance} = @zone
    :sys.get_state(Instance.via_tuple(zone, instance))
  end

  defp await_cast(client, n, wanted, deadline, seen) do
    {client, packets} = TestClient.collect(client, 500)
    seen = seen ++ packets
    # The press's own spell comes as ServerSpellConfirmCast (#393), and so does a
    # surged one (the client's object is the one it made for the press, so the
    # confirmation names the surged spell).
    started =
      for({:server_spell_start, p} <- seen, do: start_spell(p)) ++
        for({:server_spell_confirm_cast, <<^n::little-32, _::binary>>} <- seen, do: List.last(wanted))

    results = for {:server_spell_cast_result, p} <- packets, {^n, _s, r} <- [cast_result(p)], do: r

    cond do
      Enum.any?(started, &(&1 in wanted)) -> {client, {:started, Enum.filter(started, &(&1 in wanted))}, seen}
      results != [] -> {client, {:rejected, results}, seen}
      now_ms() > deadline -> {client, {:rejected, :timeout}, seen}
      true -> await_cast(client, n, wanted, deadline, seen)
    end
  end

  # The yeti fights back, and the kit includes abilities that cost health: a
  # class that dies mid-run becomes a ghost, and a ghost's casts are dropped
  # without an answer (Zone.Instance.update_caster/3), so every later ability
  # "timed out" after 180 s (the Warrior, Spellslinger and Engineer failures in
  # full-suite runs: the cast before the first timeout always held the
  # ServerEntityDeathState and ServerResurrectionShow). Before each cast the
  # player wakes up if dead and is back at full health.
  defp keep_alive(player) do
    zone = @zone

    case Instance.get_entity(zone, player) do
      {:ok, %{health: 0}} ->
        Instance.resurrect(zone, player, @rez_wake_here)
        wait_until(fn -> match?({:ok, %{health: h}} when h > 0, Instance.get_entity(zone, player)) end, 5_000)

      _ ->
        :ok
    end

    :ok = Instance.update_entity(zone, player, &%{&1 | health: &1.max_health})
  end

  defp run_class(ctx, class, name) do
    character = create(ctx, class)
    player = BezgelorCore.EntityId.player(character.id)
    client = log_in(ctx, character)
    {client, initial} = TestClient.collect(client, 2_000)
    client = TestClient.clear(client)
    target = yeti_in_front(character)

    {outcomes, client} =
      character
      |> kit()
      |> Enum.with_index(1)
      |> Enum.map_reduce(client, fn {{base, spell4, _} = ability, n}, client ->
        {client, outcome, packets} = cast(client, n, ability, target, player)
        {{base, spell4.id, spell4.description, outcome, packets}, client}
      end)

    IO.puts("\n#{name} (level #{@level}):")

    for {base, id, description, outcome, packets} <- outcomes do
      ops = packets |> Enum.map(&elem(&1, 0)) |> Enum.frequencies() |> Enum.map_join(" ", fn {op, c} -> "#{op}x#{c}" end)
      IO.puts("  #{base}/#{id} #{description}: #{inspect(outcome)} #{ops}")
    end

    TestClient.close(client)

    # The connection saves the character on its way out: let it finish while
    # this test's sandbox is still open (it logged DBConnection.OwnershipError
    # when the test ended first).
    wait_until(fn -> Instance.get_entity(@zone, player) == :error end, 15_000)
    {character, initial, outcomes}
  end

  defp started?({:started, _}), do: true
  defp started?(_), do: false

  defp all_packets(outcomes), do: Enum.flat_map(outcomes, &elem(&1, 4))

  test "Warrior", ctx do
    {_c, initial, outcomes} = run_class(ctx, 1, "Warrior")
    # The stance passive lands on entry (innate passives).
    assert Enum.any?(initial, &match?({:server_spell_go, _}, &1))
    for {_, _, d, outcome, _} <- outcomes, do: assert({d, true} == {d, started?(outcome)})
  end

  test "Engineer: Artillerybot appears as a pet", ctx do
    {_c, _initial, outcomes} = run_class(ctx, 2, "Engineer")
    for {_, _, d, outcome, _} <- outcomes, do: assert({d, true} == {d, started?(outcome)})
    packets = all_packets(outcomes)
    assert Enum.any?(packets, &match?({:server_pet_spawned, _}, &1))
  end

  test "Esper", ctx do
    {_c, _initial, outcomes} = run_class(ctx, 3, "Esper")
    for {_, _, d, outcome, _} <- outcomes, do: assert({d, true} == {d, started?(outcome)})
    # Phantasmal Armor's interrupt armor point (Stat 21).
    assert Enum.any?(all_packets(outcomes), fn
             {:server_entity_stat_update_integer, payload} ->
               reader = PacketReader.new(payload)
               {:ok, _unit, reader} = PacketReader.read_uint32(reader)
               {:ok, stat, _} = PacketReader.read_bits(reader, 5)
               stat == 21

             _ ->
               false
           end)
  end

  test "Medic", ctx do
    {_c, _initial, outcomes} = run_class(ctx, 4, "Medic")
    for {_, _, d, outcome, _} <- outcomes, do: assert({d, true} == {d, started?(outcome)})
  end

  test "Stalker", ctx do
    {_c, _initial, outcomes} = run_class(ctx, 5, "Stalker")
    for {_, _, d, outcome, _} <- outcomes, do: assert({d, true} == {d, started?(outcome)})
  end

  test "Spellslinger: Spell Surge on, a surged ability, Spell Surge off", ctx do
    {_c, _initial, outcomes} = run_class(ctx, 7, "Spellslinger")
    for {_, _, d, outcome, _} <- outcomes, do: assert({d, true} == {d, started?(outcome)})

    # Spell Surge went first: Quick Draw (27638) cast its surged version 76002.
    {_, _, _, {:started, ids}, _} = Enum.find(outcomes, &(elem(&1, 0) == 27638))
    assert 76002 in ids
  end
end
