defmodule BezgelorWorld.Instances.DirectoryTest do
  @moduledoc "Map locks, occupancy, resets and pending removals (pure; instanced maps F4)."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Instances.{Directory, Rules}

  @world 3404

  defp req(cid, extra \\ %{}) do
    Map.merge(
      %{
        character_id: cid,
        group_id: nil,
        world_id: @world,
        kind: :expedition,
        difficulty: 0,
        max_players: 5,
        lockout: :none,
        creation_limit: {10, 3_600_000}
      },
      extra
    )
  end

  defp enter(dir, req, now \\ 0) do
    {:ok, key, _how, dir} = Directory.resolve(dir, req, now)
    {key, Directory.entered(dir, key, req.character_id, self())}
  end

  describe "map locks" do
    test "a group shares one instance; a player outside it gets their own" do
      dir = Directory.new()
      {k1, dir} = enter(dir, req(1, %{group_id: 77}))
      {k2, dir} = enter(dir, req(2, %{group_id: 77}))
      {k3, dir} = enter(dir, req(3))

      assert k1 == k2
      assert k3 != k1
      assert {@world, id} = k1
      assert id >= 2
      assert map_size(dir.instances[k1].occupants) == 2
      assert dir.instances[k1].owner == {:group, 77}
      assert dir.instances[k3].owner == {:solo, 3}
    end

    test "the same player comes back to the same instance until it's gone" do
      dir = Directory.new()
      {k1, dir} = enter(dir, req(1))
      dir = Directory.left(dir, k1, 1, 10)
      {k2, dir} = enter(dir, req(1), 20)
      assert k1 == k2

      dir = Directory.unloaded(dir, k1)
      {k3, _dir} = enter(dir, req(1), 30)
      assert k3 != k1
    end

    test "difficulties are separate instances" do
      dir = Directory.new()
      {k1, dir} = enter(dir, req(1, %{group_id: 5}))
      {k2, _dir} = enter(dir, req(2, %{group_id: 5, difficulty: 1}))
      assert k1 != k2
    end

    test "numbering continues above the saved instances" do
      assert {:ok, {@world, 101}, :created, _} = Directory.resolve(Directory.new(100), req(1), 0)
    end
  end

  describe "lockouts" do
    test "a saved character goes back to its saved instance, recreated with its defeated encounters" do
      dir = Directory.new(500)
      saved = %{instance_id: 42, encounters: ["kondovich"]}

      assert {:ok, {@world, 42}, :created, dir} = Directory.resolve(dir, req(1, %{saved: saved}), 0)
      assert dir.instances[{@world, 42}].defeated == ["kondovich"]
      # Numbering never reuses a saved id.
      assert dir.next_id == 501
    end

    test "saved to one instance while the group is in another: refused" do
      dir = Directory.new()
      {k, dir} = enter(dir, req(1, %{group_id: 9}))
      {_, other} = k
      saved = %{instance_id: other + 100, encounters: []}

      assert {:error, :different_saved_instance} =
               Directory.resolve(dir, req(2, %{group_id: 9, saved: saved}), 0)
    end

    test "saved to the group's instance: in" do
      dir = Directory.new()
      {{_, id} = k, dir} = enter(dir, req(1, %{group_id: 9}))
      assert {:ok, ^k, :joined, _} = Directory.resolve(dir, req(2, %{group_id: 9, saved: %{instance_id: id, encounters: []}}), 0)
    end
  end

  describe "limits" do
    test "a full instance refuses newcomers but not players already in it" do
      dir = Directory.new()
      {k, dir} = enter(dir, req(1, %{group_id: 3, max_players: 2}))
      {^k, dir} = enter(dir, req(2, %{group_id: 3, max_players: 2}))
      assert {:error, :full} = Directory.resolve(dir, req(3, %{group_id: 3, max_players: 2}), 0)
      assert {:ok, ^k, :joined, _} = Directory.resolve(dir, req(2, %{group_id: 3, max_players: 2}), 0)
    end

    test "the instance creation limit per hour (NF MaxInstances)" do
      dir =
        Enum.reduce(1..3, Directory.new(), fn n, dir ->
          {:ok, key, :created, dir} = Directory.resolve(dir, req(1, %{creation_limit: {3, 1000}}), n)
          Directory.unloaded(dir, key)
        end)

      assert {:error, :limit_exceeded} = Directory.resolve(dir, req(1, %{creation_limit: {3, 1000}}), 10)
      assert {:ok, _, :created, _} = Directory.resolve(dir, req(1, %{creation_limit: {3, 1000}}), 2_000)
      assert {:ok, _, :created, _} = Directory.resolve(dir, req(1, %{creation_limit: {3, 1000}, bypass_limit: true}), 10)
    end

    test "a house that starts anew takes none of the hour's runs" do
      house = %{kind: :residence, owner: {:residence, 5}, bypass_limit: true, creation_limit: {3, 1000}}

      dir =
        Enum.reduce(1..5, Directory.new(), fn n, dir ->
          {:ok, key, :created, dir} = Directory.resolve(dir, req(1, house), n)
          Directory.unloaded(dir, key)
        end)

      assert {:ok, _, :created, _} = Directory.resolve(dir, req(1, %{creation_limit: {3, 1000}}), 10)
    end

    test "a run that has ended is joined while somebody is in it, and is not once it is empty" do
      {k, dir} = enter(Directory.new(), req(1, %{group_id: 3}))
      dir = Directory.finished(dir, k)
      assert {:ok, ^k, :joined, _} = Directory.resolve(dir, req(2, %{group_id: 3}), 0)
      dir = Directory.left(dir, k, 1, 0)
      assert {:ok, other, :created, dir} = Directory.resolve(dir, req(2, %{group_id: 3}), 0)
      assert other != k
      assert {:ok, ^other, :joined, _} = Directory.resolve(dir, req(1, %{group_id: 3}), 0)
    end

    test "a GM sends a player into a given instance; an unknown one is refused" do
      dir = Directory.new()
      {k, dir} = enter(dir, req(1))
      {_, id} = k
      assert {:ok, ^k, :joined, _} = Directory.resolve(dir, req(9, %{instance_id: id}), 0)
      assert {:error, :instance_not_found} = Directory.resolve(dir, req(9, %{instance_id: id + 1}), 0)
    end
  end

  describe "occupancy and unloading" do
    test "an instance unloads only after being empty long enough" do
      dir = Directory.new()
      {k, dir} = enter(dir, req(1))
      assert Directory.due_unloads(dir, 1_000_000, 600_000) == []

      dir = Directory.left(dir, k, 1, 1_000)
      assert Directory.due_unloads(dir, 500_000, 600_000) == []
      assert Directory.due_unloads(dir, 601_000, 600_000) == [k]

      # Someone loading in stops the clock.
      {:ok, ^k, :joined, dir} = Directory.resolve(dir, req(1), 300_000)
      assert Directory.due_unloads(dir, 2_000_000, 600_000) == []
    end

    test "a reservation that never turns into an entry lapses" do
      dir = Directory.new()
      {:ok, k, :created, dir} = Directory.resolve(dir, req(1), 0)
      dir = Directory.expire_reservations(dir, 200_000, 120_000)
      assert dir.instances[k].reserved == %{}
      assert dir.instances[k].empty_since == 200_000
    end

    test "unloading forgets the bindings to the instance" do
      dir = Directory.new()
      {k, dir} = enter(dir, req(1, %{group_id: 4}))
      dir = Directory.unloaded(dir, k)
      assert dir.bindings == %{}
      refute Directory.alive?(dir, k)
    end
  end

  describe "resets" do
    test "instances nobody is in are reset; occupied ones are reported in use" do
      dir = Directory.new()
      {k1, dir} = enter(dir, req(1, %{world_id: 382}))
      {k2, dir} = enter(dir, req(1, %{world_id: 3404}))
      dir = Directory.left(dir, k1, 1, 5)

      {results, stop, dir} = Directory.reset(dir, {:solo, 1}, :all)
      assert Enum.sort(results) == [{382, :reset}, {3404, :in_use}]
      assert stop == [k1]
      refute Directory.alive?(dir, k1)
      assert Directory.alive?(dir, k2)
    end

    test "a reset scoped to one world leaves the others" do
      dir = Directory.new()
      {k1, dir} = enter(dir, req(1, %{world_id: 382}))
      {k2, dir} = enter(dir, req(1, %{world_id: 3404}))
      dir = dir |> Directory.left(k1, 1, 5) |> Directory.left(k2, 1, 5)

      {[{382, :reset}], [^k1], dir} = Directory.reset(dir, {:solo, 1}, 382)
      assert Directory.alive?(dir, k2)
    end
  end

  describe "pending removal (group membership)" do
    test "leaving the group starts the countdown, rejoining cancels it, running out removes" do
      dir = Directory.new()
      {k, dir} = enter(dir, req(1, %{group_id: 7}))
      {^k, dir} = enter(dir, req(2, %{group_id: 7}))

      groups = %{1 => 7, 2 => nil}
      {started, [], dir} = Directory.group_check(dir, &groups[&1], 0, 30_000)
      assert [{2, ^k, _}] = started

      # Nothing new on the next check; then it runs out.
      {[], [], dir} = Directory.group_check(dir, &groups[&1], 1_000, 30_000)
      assert {[], dir} = Directory.due_removals(dir, 29_999)
      assert {[{2, ^k, pid}], dir} = Directory.due_removals(dir, 30_000)
      assert pid == self()
      assert dir.removals == %{}

      # Rejoining in time cancels.
      {[{2, ^k, _}], [], dir} = Directory.group_check(dir, &groups[&1], 40_000, 30_000)
      {[], [{2, ^k, _}], dir} = Directory.group_check(dir, &%{1 => 7, 2 => 7}[&1], 41_000, 30_000)
      assert dir.removals == %{}
    end

    test "leaving now takes the pending removal" do
      dir = Directory.new()
      {k, dir} = enter(dir, req(2, %{group_id: 7}))
      {_, _, dir} = Directory.group_check(dir, fn _ -> nil end, 0, 30_000)
      assert {{^k, _pid}, dir} = Directory.take_removal(dir, 2)
      assert {nil, _} = Directory.take_removal(dir, 2)
    end
  end

  describe "rules" do
    test "world kinds from the World table and the instance data" do
      assert Rules.kind(3404) == :expedition
      assert Rules.kind(382) == :dungeon
      assert Rules.kind(1462) == :raid
      assert Rules.kind(1323) == :adventure
      assert Rules.kind(426) == :open
      assert Rules.kind(1634) == :open
      refute Rules.instanced?(426)
      assert Rules.instanced?(3404)
      assert Rules.max_players(1462) == 20
      assert Rules.max_players(3404) == 5
      assert Rules.lockout_period(1462) == :weekly
      assert Rules.lockout_period(382) == :none
    end

    test "resets: next Wednesday 10:00 UTC weekly, next 10:00 UTC daily" do
      # 2026-10-11 is a Sunday.
      now = ~U[2026-10-11 12:00:00Z]
      assert Rules.reset_at(:weekly, now) == ~U[2026-10-14 10:00:00Z]
      assert Rules.reset_at(:daily, now) == ~U[2026-10-12 10:00:00Z]
      assert Rules.reset_at(:daily, ~U[2026-10-11 09:00:00Z]) == ~U[2026-10-11 10:00:00Z]
      assert Rules.reset_at(:weekly, ~U[2026-10-14 09:59:00Z]) == ~U[2026-10-14 10:00:00Z]
      assert Rules.reset_at(:weekly, ~U[2026-10-14 10:00:00Z]) == ~U[2026-10-21 10:00:00Z]
      assert Rules.reset_at(:none, now) == nil
    end

    test "settings and the game mode dialog" do
      assert Rules.settings(nil) == %{difficulty: 0, prime_level: 0, flags: 0}
      assert %{difficulty: 1, flags: 1} = Rules.settings(%{difficulty: 1, prime_level: 3})
      assert %{difficulty: 0, flags: 1} = Rules.settings(%{difficulty: 0, rally: true})

      dungeon = Rules.game_mode_dialog(99, 382, nil, 20)
      assert %{difficulty: 3, existing_difficulty: 2, is_raid: false, max_prime_level_world: 15, prime_allowed: true} = dungeon
      assert dungeon.parameters == 0x201

      raid = Rules.game_mode_dialog(99, 1462, %{difficulty: 1, prime_level: 2}, 0)
      assert %{difficulty: 2, is_raid: true, existing_difficulty: 1, existing_prime_level: 2} = raid
    end

    test "portal level ranges: below the minimum is refused, above is allowed" do
      assert Rules.portal_levels(13) == {17, 20}
      refute Rules.level_ok?({17, 20}, 3)
      assert Rules.level_ok?({17, 20}, 17)
      assert Rules.level_ok?({17, 20}, 50)
      assert Rules.level_ok?({0, 0}, 1)
      assert Rules.pending_removal_ms() == 30_000
    end
  end
end
