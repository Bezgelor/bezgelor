defmodule BezgelorWorld.WireRecordingTest do
  @moduledoc """
  The wire-recording format (`BezgelorWorld.WireRecording`) and the replay's masks
  (`BezgelorWorld.WireReplay.masked/2`), without a server: what is written, what is read
  back, and that a secret is never written whatever bit it starts at.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data
  @moduletag :tmp_dir

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{WireRecording, WireReplay}

  @session_key <<0x5E, 0xC2, 0xE7, 0x01, 0x9A, 0x44, 0x13, 0xD0, 0x7B, 0x2C, 0x88, 0xF1, 0x06,
                 0x3E, 0xA5, 0x59>>
  @email "replay-secret@test.invalid"

  defp op(name), do: BezgelorProtocol.Opcode.to_integer(name)

  test "only one message can move among its neighbors after the specified anchor" do
    packet = fn name -> %{name: name, opcode: op(name), seq: 1, payload: <<0>>} end
    start = packet.(:server_achievement_init)
    list = packet.(:server_datacube_update_list)
    props = packet.(:server_entity_properties_update)
    health = packet.(:server_player_health_update)
    chat = packet.(:server_chat_zone_change)
    opts = [interleave: {start.name, list.name, [props.name, health.name]}]
    recorded = [start, list, props, health, chat]
    later = [start, props, health, list, chat]

    assert {:error, _} = WireReplay.compare_messages(recorded, later, [])
    assert :ok = WireReplay.compare_messages(recorded, later, opts)
    assert :ok = WireReplay.compare_messages(later, [start, props, list, health, chat], opts)

    for changed <- [
          [start, props, health, chat],
          [start, list, props, list, health, chat],
          [start, props, health, %{list | payload: <<1>>}, chat],
          [start, health, props, list, chat],
          [list, start, props, health, chat],
          [start, props, health, chat, list]
        ] do
      assert {:error, _} = WireReplay.compare_messages(recorded, changed, opts)
    end

    assert {:error, _} = WireReplay.compare_messages(tl(recorded), tl(later), opts)
  end

  test "the empty login snapshot follows its tracker while stats and chat keep their order" do
    packet = fn name -> %{name: name, opcode: op(name), seq: 1, payload: <<0>>} end
    start = packet.(:server_achievement_init)
    list = %{packet.(:server_datacube_update_list) | payload: <<0::64>>}
    character = packet.(:server_character_list)
    changed = %{character | payload: <<1>>}
    broadcast = packet.(:server_realm_broadcast)
    opts = [interleave: :login_datacubes]

    others =
      Enum.map(
        [
          :server_entity_properties_update,
          :server_player_health_update,
          :server_resurrection_state,
          :server_plane_visibility_spell_slinger_void,
          :server_chat_zone_change,
          :server_chat_join,
          :server_chat_join,
          :server_chat_join,
          :server_path_set_current_episode
        ],
        packet
      )
      |> Enum.with_index(fn event, index -> %{event | payload: <<index>>} end)

    recorded = [start, list | others]

    for index <- 0..length(others) do
      variant = [start | List.insert_at(others, index, list)]
      assert :ok = WireReplay.compare_messages(recorded, variant, opts)
      assert :ok = WireReplay.compare_messages(variant, recorded, opts)

      assert {:error, mismatch} =
               WireReplay.compare_messages(recorded, variant ++ [broadcast], opts)

      assert mismatch =~ "server_realm_broadcast"

      assert {:error, field} =
               WireReplay.compare_messages([character | recorded], [changed | variant], opts)

      assert field =~ "expected server_character_list"
      assert field =~ "first differing bit"
    end

    populated = %{list | payload: <<1::64>>}

    assert {:error, _} =
             WireReplay.compare_messages(
               [start, populated | others],
               [start | others] ++ [populated],
               opts
             )

    assert {:error, _} = WireReplay.compare_messages([list | others], others ++ [list], opts)

    for name <- [
          :server_datacube_update,
          :server_galactic_archive_update,
          :server_zone_map,
          :server_change_world
        ] do
      next = packet.(name)

      assert {:error, _} =
               WireReplay.compare_messages([start, list, next], [start, next, list], opts)
    end

    for changed <- [
          [list, start | others],
          [start | others],
          [start, list, list | others],
          [start, %{list | payload: <<1::64>>} | others],
          [start, list | Enum.slide(others, 0, 1)],
          [start, list | Enum.slide(others, 5, 6)]
        ] do
      assert {:error, _} = WireReplay.compare_messages(recorded, changed, opts)
    end
  end

  test "a recording reads back as it was written", %{tmp_dir: dir} do
    path = Path.join(dir, "session.jsonl")

    recorder =
      path
      |> WireRecording.open(scenario: "format round trip")
      |> WireRecording.add_secrets([@session_key, @email])
      |> WireRecording.message(:server, op(:server_hello), :server_hello, <<1, 2, 3>>)
      |> WireRecording.message(
        :client,
        op(:client_hello_realm),
        :client_hello_realm,
        <<0::32, @session_key::binary>>
      )
      |> WireRecording.message(:client, op(:server0635), :server0635, <<7, 0, 0, 0>>, auto: true)
      |> WireRecording.close(:client)

    assert recorder.io == nil
    hello_op = op(:server_hello)
    {header, events} = WireRecording.read!(path)

    assert %{
             "format" => 1,
             "kind" => "bezgelor-wire",
             "server" => "world",
             "scenario" => "format round trip"
           } = header

    assert [
             %{
               seq: 1,
               from: :server,
               opcode: ^hello_op,
               name: :server_hello,
               payload: <<1, 2, 3>>,
               auto: false
             },
             %{seq: 2, from: :client, name: :client_hello_realm, redacted: "credentials"} = hello,
             %{seq: 3, from: :client, name: :server0635, payload: <<7, 0, 0, 0>>, auto: true},
             %{seq: 4, closed: :client}
           ] = events

    refute Map.has_key?(hello, :payload)
  end

  test "ClientHelloRealm is written without its body: no session key, no email", %{tmp_dir: dir} do
    path = Path.join(dir, "hello.jsonl")

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(42)
      |> PacketWriter.write_bytes(@session_key)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(@email)
      |> PacketWriter.write_uint32(3)
      |> PacketWriter.to_binary()

    path
    |> WireRecording.open()
    |> WireRecording.message(:client, op(:client_hello_realm), :client_hello_realm, payload)
    |> WireRecording.close(:client)

    text = File.read!(path)
    refute text =~ Base.encode16(@session_key, case: :lower)
    refute text =~ Base.encode16(@session_key)
    refute text =~ @email

    refute text =~
             Base.encode16(:unicode.characters_to_binary(@email, :utf8, {:utf16, :little}),
               case: :lower
             )
  end

  # A server message that (by a bug) echoed the session key or the email must fail the
  # recording instead of writing it, wherever in the bit stream the field starts.
  for shift <- [0, 1, 3, 5, 7] do
    test "a body holding the session key from bit #{shift} on is refused", %{tmp_dir: dir} do
      writer = PacketWriter.new()

      writer =
        if unquote(shift) > 0,
          do: PacketWriter.write_bits(writer, 0, unquote(shift)),
          else: writer

      leak =
        writer
        |> PacketWriter.write_bytes(@session_key)
        |> PacketWriter.flush_bits()
        |> PacketWriter.to_binary()

      assert WireRecording.leaks?(leak, [@session_key])

      recorder =
        dir
        |> Path.join("leak.jsonl")
        |> WireRecording.open()
        |> WireRecording.add_secrets([@session_key])

      assert_raise RuntimeError, ~r/refusing to record :server_character_list/, fn ->
        WireRecording.message(
          recorder,
          :server,
          op(:server_character_list),
          :server_character_list,
          leak
        )
      end
    end
  end

  test "a body holding the email as a wide string, or the key as hex text, is refused" do
    wide =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 3)
      |> PacketWriter.write_wide_string(@email)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    assert WireRecording.leaks?(wide, [@email])
    assert WireRecording.leaks?("key=" <> Base.encode16(@session_key), [@session_key])

    refute WireRecording.leaks?(:crypto.strong_rand_bytes(64) <> "other@test.invalid", [
             @session_key,
             @email
           ])
  end

  test "masks blank bit ranges counted from the lowest bit of the first byte" do
    assert WireReplay.masked(<<0xFF, 0xFF>>, [{0, 4}]) == <<0xF0, 0xFF>>
    assert WireReplay.masked(<<0xFF, 0xFF>>, [{6, 4}]) == <<0x3F, 0xFC>>
    assert WireReplay.masked(<<0xFF, 0xFF, 0xFF>>, [{0, 8}, {16, 8}]) == <<0, 0xFF, 0>>
    assert WireReplay.masked(<<1, 2, 3>>, :all) == <<>>
    assert WireReplay.masked(<<>>, [{0, 8}]) == <<>>
  end
end
