defmodule BezgelorWorld.Travel.TeleportShortcutsHandlerTest do
  @moduledoc """
  `/c tp npc`, `/c tp quest`, `/c tp next` and `/c tp challenge` through the real handlers (the client's ClientCheat, as a
  tester types them): the alias, the replies, the list and the pick kept in the connection's session, the
  teleport itself, and the permission. Laveka 30526 and 'Moodoo Voodoo' 6667 are in Celestion (world 51).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, PacketReader, PacketWriter}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.Handler.ClientCheatHandler
  alias BezgelorWorld.Zone.InstanceSupervisor

  # A small real world (a World table entry without creature spawns).
  @start_world 625
  @celestion 51
  @laveka_spawn {1621.34, -958.42, -2060.85}

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

    {:ok, account} =
      Accounts.create_account("tp#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "TpRealm", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Tptester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: @start_world,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    on_exit(fn ->
      for world <- [@start_world, @celestion], do: InstanceSupervisor.stop_instance(world, 1)
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, character: character, state: log_in(state, character)}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, _packets, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {:reply_multi_world_encrypted, _entry, state} = WorldEntryHandler.handle(<<>>, state)
    state
  end

  # What the stock client sends for "/c tp ...": the text after "/c".
  defp cheat(text),
    do: PacketWriter.new() |> PacketWriter.write_wide_string(text) |> PacketWriter.to_binary()

  defp run(state, line) do
    {:reply_multi_world_encrypted, packets, state} = ClientCheatHandler.handle(cheat(line), state)
    {packets, state}
  end

  defp texts(packets) do
    for {:server_chat, payload} <- packets, do: system_text(payload)
  end

  defp system_text(payload) do
    {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, _chat_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _from_realm_id, r} = PacketReader.read_bits(r, 14)
    {:ok, _from_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _from_name, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    text
  end

  # ServerChangeWorld: WorldId 15 bits, then position, yaw, pitch floats.
  defp change_world(packets) do
    {:server_world_enter, payload} = List.keyfind(packets, :server_world_enter, 0)
    <<bits::little-176>> = payload <> <<0::size(176 - bit_size(payload))>>
    import Bitwise
    world_id = bits &&& 0x7FFF

    <<x::little-float-32, y::little-float-32, z::little-float-32, yaw::little-float-32>> =
      <<bits >>> 15::little-128>>

    %{world_id: world_id, position: {x, y, z}, yaw: yaw}
  end

  defp horizontal({ax, _, az}, {bx, _, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(az - bz, 2))

  test "tp npc with a unique name goes to the creature and says where", %{state: state} do
    {packets, state} = run(state, "tp npc Laveka's Campfire")

    assert %{world_id: @celestion} = change_world(packets)
    assert ["To Laveka's Campfire (Celestion, Celestial River)"] = texts(packets)
    assert state.session_data.pending_teleport
  end

  test "tp npc by creature id lands 2 units in front of the spawn", %{state: state} do
    {packets, _state} = run(state, "tp npc 30526")

    assert %{world_id: @celestion, position: position} = change_world(packets)
    assert_in_delta horizontal(position, @laveka_spawn), 2.0, 0.01
    assert ["To Apprentice Laveka (Celestion, Celestial River)"] = texts(packets)
  end

  test "tp npc with an ambiguous name lists, then /c tp npc <n> picks", %{state: state} do
    {packets, state} = run(state, "tp npc laveka")

    refute List.keymember?(packets, :server_world_enter, 0)
    [header | lines] = texts(packets)
    assert header =~ "/c tp npc <number>"
    assert length(lines) == 3
    assert Enum.any?(lines, &(&1 =~ ~r/^\d\. Laveka's Knife - Celestion, Celestial River$/))
    refute state.session_data[:pending_teleport]

    [knife_number] =
      for line <- lines, line =~ "Laveka's Knife", [_, n] <- [Regex.run(~r/^(\d)\./, line)], do: n

    {packets, state} = run(state, "tp npc #{knife_number}")

    assert %{world_id: @celestion} = change_world(packets)
    assert ["To Laveka's Knife (Celestion, Celestial River)"] = texts(packets)
    assert state.session_data.pending_teleport
  end

  test "tp npc with an unknown name says so and does not move", %{state: state} do
    {packets, state} = run(state, "tp npc zzzqq nobody")

    assert [text] = texts(packets)
    assert text =~ "No creature called 'zzzqq nobody'"
    refute List.keymember?(packets, :server_world_enter, 0)
    refute state.session_data[:pending_teleport]
  end

  # One test per form: a character that has left its world cannot teleport from there a second time.
  for {form, line} <- [{"by id", "tp quest 6667"}, {"by title words", "tp quest moodoo voodoo"}] do
    test "tp quest #{form} goes to the giver", %{state: state} do
      {packets, _} = run(state, unquote(line))
      assert %{world_id: @celestion} = change_world(packets)

      assert ["To Apprentice Laveka (Celestion, Celestial River), who gives 'Moodoo Voodoo'"] =
               texts(packets)
    end
  end

  test "tp challenge by an unknown id says so", %{state: state} do
    {packets, state} = run(state, "tp challenge 99999999")
    assert ["No challenge has the id 99999999."] = texts(packets)
    refute state.session_data[:pending_teleport]
  end

  test "tp next with no quest says so", %{state: state} do
    {packets, state} = run(state, "tp next")

    assert ["You have no quest to follow."] = texts(packets)
    refute state.session_data[:pending_teleport]
  end

  test "tp is an alias of teleport: the old forms work under it, and the usage names the new ones",
       %{state: state} do
    {packets, _} = run(state, "tp coordinates 1 2 3 #{@celestion}")
    assert %{world_id: @celestion, position: {1.0, 2.0, 3.0}} = change_world(packets)

    {packets, _} = run(state, "tp")
    assert [usage] = texts(packets)
    assert usage =~ "/c tp npc" and usage =~ "/c tp quest" and usage =~ "/c tp next" and
             usage =~ "/c tp challenge"

    {packets, _} = run(state, "help")
    assert [help] = texts(packets)
    assert help =~ "/c tp npc <name or id>" and help =~ "/c tp next" and help =~ "/c tp challenge"
  end

  test "without the permission (and without the dev flag) none of the forms work", %{state: state} do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, false)

    for line <- ["tp npc 30526", "tp quest 6667", "tp next", "tp challenge 328"] do
      {packets, state} = run(state, line)
      assert [denied] = texts(packets)
      assert denied =~ "You don't have permission to use this command"
      refute List.keymember?(packets, :server_world_enter, 0)
      refute state.session_data[:pending_teleport]
    end
  end
end
