defmodule BezgelorWorld.WorldBoss.DbStoreTest do
  @moduledoc "The world bosses' schedule on the database: written behind the zone, read when it starts."
  use BezgelorDb.DataCase

  alias BezgelorDb.WorldBosses
  alias BezgelorWorld.WorldBoss.DbStore

  @arrives ~U[2026-12-23 10:00:00.123456Z]
  @leaves ~U[2026-12-30 10:00:00.123456Z]

  test "nothing saved is nil; a saved schedule is read back; the latest write counts" do
    world = 980_000 + System.unique_integer([:positive])
    assert DbStore.load(world, "kraggar") == {:ok, nil}

    :ok = DbStore.save(world, "kraggar", %{arrives_at: @arrives, leaves_at: nil})
    assert DbStore.load(world, "kraggar") == {:ok, %{arrives_at: @arrives, leaves_at: nil}}

    :ok = DbStore.save(world, "kraggar", %{arrives_at: @arrives, leaves_at: @leaves})
    :ok = DbStore.save(world, "kraggar", %{arrives_at: @leaves, leaves_at: nil})
    assert DbStore.load(world, "kraggar") == {:ok, %{arrives_at: @leaves, leaves_at: nil}}
  end

  test "one row per boss and world" do
    world = 980_000 + System.unique_integer([:positive])
    :ok = DbStore.save(world, "kraggar", %{arrives_at: @arrives, leaves_at: nil})
    :ok = DbStore.save(world, "grendelus", %{arrives_at: @leaves, leaves_at: nil})
    :ok = DbStore.save(world + 1, "kraggar", %{arrives_at: @leaves, leaves_at: nil})

    assert {:ok, %{arrives_at: @arrives}} = DbStore.load(world, "kraggar")
    assert %{leaves_at: nil} = WorldBosses.get_schedule(world, "grendelus")
    assert {:ok, %{arrives_at: @leaves}} = DbStore.load(world + 1, "kraggar")
  end
end
