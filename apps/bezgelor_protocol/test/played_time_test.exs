defmodule BezgelorProtocol.PlayedTimeTest do
  @moduledoc """
  Time played (/played): what the connection counts, what the database keeps, and the answer's layout.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Characters, Repo}
  alias BezgelorProtocol.{PacketReader, PacketWriter, PlayedTime}
  alias BezgelorProtocol.Packets.World.ServerPlayedResponse

  setup do
    account = create_account("played#{System.unique_integer([:positive])}")
    character = create_character!(account.id)
    {:ok, character: character}
  end

  defp reload(c), do: Characters.get_character(c.id)

  test "saving adds the time not yet counted, once", %{character: c} do
    session = %{character: c, played_counted_at: System.monotonic_time(:second) - 90}

    session = PlayedTime.save(session)
    assert reload(c).time_played_total in 90..92
    assert reload(c).time_played_level in 90..92

    PlayedTime.save(session)
    assert reload(c).time_played_total in 90..93
  end

  test "stopping saves and stops counting", %{character: c} do
    session = %{character: c, played_counted_at: System.monotonic_time(:second) - 30, played_token: make_ref()}

    session = PlayedTime.stop(session)
    assert reload(c).time_played_total >= 30
    assert PlayedTime.pending(session) == 0
    refute Map.has_key?(session, :played_counted_at)
  end

  test "a database that does not answer ends nothing: the time goes into the next save", %{character: c} do
    session = %{character: c, played_counted_at: System.monotonic_time(:second) - 90, played_token: make_ref()}

    Repo.put_dynamic_repo(:no_database_here)
    assert PlayedTime.save(session) == session

    Repo.put_dynamic_repo(Repo)
    PlayedTime.save(session)
    assert reload(c).time_played_total in 90..92
  end

  test "at the end there is no next save: the time is queued, and written once", %{character: c} do
    session = %{character: c, played_counted_at: System.monotonic_time(:second) - 90, played_token: make_ref()}

    Repo.put_dynamic_repo(:no_database_here)
    refute Map.has_key?(PlayedTime.stop(session), :played_counted_at)

    Repo.put_dynamic_repo(Repo)
    :ok = BezgelorDb.WriteBehind.flush(c.id)
    assert reload(c).time_played_total in 90..92
  end

  test "a token of an earlier session ends its chain", %{character: c} do
    session = %{character: c, played_counted_at: 0, played_token: make_ref()}
    assert PlayedTime.tick(session, make_ref()) == session
  end

  test "a new level starts the level's time again; the same level keeps it", %{character: c} do
    Characters.add_played(c.id, 100)

    :ok = Characters.set_experience(c.id, 10, c.level)
    assert reload(c).time_played_level == 100

    :ok = Characters.set_experience(c.id, 20, c.level + 1)
    assert reload(c).time_played_level == 0
    assert reload(c).time_played_total == 100
  end

  test "an admin level change starts it again too", %{character: c} do
    Characters.add_played(c.id, 100)
    {:ok, _} = Characters.admin_set_level(reload(c), c.level + 5)
    assert reload(c).time_played_level == 0
  end

  test "the answer is a FILETIME and three counts" do
    packet = %ServerPlayedResponse{created_at: 1, session: 2, total: 3, level: 4}
    {:ok, writer} = ServerPlayedResponse.write(packet, PacketWriter.new())
    bin = PacketWriter.to_binary(writer)
    assert byte_size(bin) == 20

    r = PacketReader.new(bin)
    {:ok, low, r} = PacketReader.read_uint32(r)
    {:ok, high, r} = PacketReader.read_uint32(r)
    {:ok, session, r} = PacketReader.read_uint32(r)
    {:ok, total, r} = PacketReader.read_uint32(r)
    {:ok, level, _} = PacketReader.read_uint32(r)
    assert {low, high, session, total, level} == {1, 0, 2, 3, 4}
  end
end
