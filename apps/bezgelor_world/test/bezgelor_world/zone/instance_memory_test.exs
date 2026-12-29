defmodule BezgelorWorld.Zone.InstanceMemoryTest do
  @moduledoc """
  A zone keeps the terrain cells its lines of sight have read (`BezgelorData.Terrain.heights/2`) as binaries outside
  its heap. They alone are more than the VM lets a process keep there before it cleans the whole heap, which frees
  none of them, so it would clean it over and over. The zone's process asks for more room.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorWorld.Zone.InstanceSupervisor

  # What `Terrain.heights/2` keeps at most, and the bytes of a cell.
  @cells 1_024
  @cell_bytes 578
  @rounds 400

  setup do
    zone_id = System.unique_integer([:positive])
    data = %{id: zone_id, name: "Test Zone", min_level: 1, max_level: 10}
    {:ok, zone} = InstanceSupervisor.start_instance(zone_id, 1, data)
    on_exit(fn -> InstanceSupervisor.stop_instance(zone_id, 1) end)
    %{zone: zone}
  end

  # How often the VM cleaned the whole heap of `pid` while `fun` ran.
  defp whole_heap_cleanups(pid, fun) do
    session = :trace.session_create(:zone_memory_test, self(), [])
    1 = :trace.process(session, pid, true, [:garbage_collection])
    fun.()
    ref = :trace.delivered(session, pid)
    assert_receive {:trace_delivered, ^pid, ^ref}, 5_000
    :trace.session_destroy(session)
    count(pid, :gc_major_start, 0)
  end

  defp count(pid, event, n) do
    receive do
      {:trace, ^pid, ^event, _} -> count(pid, event, n + 1)
      {:trace, ^pid, _, _} -> count(pid, event, n)
    after
      0 -> n
    end
  end

  # Runs in the process: the cells it keeps, then garbage as the zone's ticks make it.
  defp keep_cells,
    do: Process.put(:cells, for(i <- 1..@cells, do: :binary.copy(<<i::16>>, div(@cell_bytes, 2))))

  defp make_garbage, do: Enum.sum(Enum.map(1..20_000, &(&1 * 2)))

  test "the terrain cells a zone keeps do not make it clean its whole heap over and over", %{
    zone: zone
  } do
    in_zone = fn work ->
      :sys.replace_state(zone, fn state ->
        work.()
        state
      end)
    end

    in_zone.(&keep_cells/0)

    n = whole_heap_cleanups(zone, fn -> for _ <- 1..@rounds, do: in_zone.(&make_garbage/0) end)
    assert n < 10, "#{n} whole-heap collections in #{@rounds} rounds"
  end

  test "a process without the zone's setting does (so the test above looks at the right thing)" do
    parent = self()

    pid =
      spawn_link(fn ->
        keep_cells()
        send(parent, :ready)
        receive do: (:go -> :ok)
        for _ <- 1..@rounds, do: make_garbage()
        send(parent, :done)
        Process.sleep(:infinity)
      end)

    assert_receive :ready, 5_000

    n =
      whole_heap_cleanups(pid, fn ->
        send(pid, :go)
        assert_receive :done, 60_000
      end)

    assert n > 20, "#{n} whole-heap collections in #{@rounds} rounds"
  end
end
