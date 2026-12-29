defmodule BezgelorWorld.Zone.ThaydCitizensTest do
  @moduledoc """
  The citizens of our own design in Thayd (#1291, `CITIZENS` of tools/designed_spawns/generate.py): a few who stroll and
  a few who stand in talks where the people of Shade's Eve stood all year. Ordinary creatures that the captures have
  elsewhere in the city, in nobody's way.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{IdleWander, Store}
  alias BezgelorWorld.{DesignedSpawns, Vendor}
  alias BezgelorWorld.Zone.CreatureWander

  @thayd 51
  @basis "our own design, not retail's"
  # Horrible Hooligan, Shakedown Victim, Shade's Eve Revelers.
  @event [62_672, 65_078, 63_388, 63_389, 63_390, 63_391]
  # Mailbox, portal, bind point, bank.
  @used [12, 14, 19, 32]
  @services [:gossipSetId, :taxiNodeId, :bindPointId, :instancePortalId, :tradeSkillIdStation] ++
              [:tradeSkillIdTrainer, :trainerClassIdMask, :questIdGiven00, :questIdReceive00]

  defp citizens do
    for spawn <- DesignedSpawns.for_world(@thayd), (spawn.label || "") =~ @basis, do: spawn
  end

  defp strolls?(spawn), do: spawn.label =~ "who strolls"

  defp captured do
    {:ok, zone} = Store.get_creature_spawns(@thayd)
    zone.creature_spawns ++ (zone[:object_spawns] || [])
  end

  defp distance([ax, ay, az], [bx, by, bz]),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  test "about twenty, half of them stroll" do
    {strollers, talkers} = Enum.split_with(citizens(), &strolls?/1)
    assert length(strollers) in 8..14
    assert length(talkers) in 6..12
    assert length(strollers ++ talkers) <= 24
  end

  test "each who strolls has walks, and none who talks" do
    for %{creature_id: id, position: [x, y, z]} = spawn <- citizens() do
      walks = IdleWander.get(@thayd, id, {x, y, z})
      assert not is_nil(walks) == strolls?(spawn), "#{id} at #{inspect(spawn.position)}"
      if walks, do: assert(walks.evidence == :ours and not walks.post)
    end
  end

  test "everybody in a talk looks at the middle of it" do
    talkers = Enum.reject(citizens(), &strolls?/1)

    for %{position: at, rotation: [yaw | _]} = one <- talkers do
      group = for other <- talkers, distance(at, other.position) < 4.0, do: other.position
      assert length(group) in 2..3, "#{inspect(at)}"
      count = length(group)
      [mx, _, mz] = Enum.zip_with(group, &(Enum.sum(&1) / count))
      [x, _, z] = at

      # A unit faces atan2(dx, dz) = yaw + 180 degrees.
      off = :math.atan2(mx - x, mz - z) - yaw - :math.pi()
      assert :math.cos(off) > 0.99, "#{one.creature_id} at #{inspect(at)}"
    end
  end

  test "they are plain creatures the captures have in Thayd, in a look they have there" do
    looks = MapSet.new(captured(), &{&1.creature_id, &1[:display_info], &1[:outfit_info]})

    for %{creature_id: id} = spawn <- citizens() do
      assert MapSet.member?(looks, {id, spawn.display_info, spawn.outfit_info}), "#{id}"
      {:ok, row} = Store.get_creature_full(id)

      for column <- [
            :prerequisiteIdVisibility,
            :spell4IdActivate00,
            :questAnimStateId | @services
          ],
          do: assert((row[column] || 0) == 0, "#{id} #{column}")

      refute Vendor.offered?(id), "#{id}"
      assert spawn.entity_type == 0
      assert spawn.quest_id == 0
    end
  end

  test "they keep off everybody's place, and further off whom players come to" do
    units = captured()

    for %{creature_id: id, position: at} = spawn <- citizens(), unit <- units do
      apart = distance(at, unit.position)
      least = if used?(unit), do: 4.9, else: 2.4
      assert apart > least, "#{id} at #{inspect(at)}: #{unit.creature_id} is #{apart} m away"

      # Their ways too: never through a service, nor over a place of the event's people.
      if strolls?(spawn) and apart < 20 and (used?(unit) or unit.creature_id in @event) do
        [x, y, z] = at
        walks = IdleWander.get(@thayd, id, {x, y, z})

        for i <- 1..div(tuple_size(walks.places), 3) do
          place = walks |> CreatureWander.place({x, y, z}, i) |> Tuple.to_list()
          assert distance(place, unit.position) > if(used?(unit), do: 3.0, else: 0.9)
        end
      end
    end
  end

  defp used?(%{creature_id: id} = unit) do
    (unit[:entity_type] || 0) in @used or Vendor.offered?(id) or
      case Store.get_creature_full(id) do
        {:ok, row} -> Enum.any?(@services, &((row[&1] || 0) != 0))
        _ -> false
      end
  end

  test "killed by the other side they come back and pay nothing" do
    for spawn <- citizens() do
      assert spawn.respawn_time_ms == 60_000
      assert %{no_loot: true, no_experience: true} = spawn
    end
  end
end
