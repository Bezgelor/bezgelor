defmodule BezgelorWorld.Shiphand.FragmentZeroVeteranHealthTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  # As the shiphand spawns its bosses (`Scripts.Shiphand`): the veteran row at the veteran level.
  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, %{tag: :boss, aggro: false, level: level}}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Shiphand.FragmentZeroVeteranHealthTest do
  @moduledoc """
  Report 2194: in veteran Fragment Zero the Life-Overseer's health read as negative and counted down from zero, while
  its bar looked right. The client keeps a unit's health as the signed 32-bit value of the last Health it was sent
  (ServerEntityCreate's Health stat, ServerEntityHealthUpdate) and its maximum as BaseHealth (property 7): this checks
  the values a viewer is sent for the veteran boss (Creature2 69635, level 50, tuned to the archived 89,883 health),
  from its spawn through a hit to its death.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Script.{Encounter, EncounterSpec}
  alias BezgelorWorld.Shiphand.FragmentZeroVeteranHealthTest.Spawner

  @veteran_overseer 69_635
  @tuned_health 89_883
  @base_health 7
  @boss_at {100.0, 0.0, 100.0}

  defp spec do
    {_, spec} =
      Enum.find(EncounterSpec.load_instance_encounters(), fn {_, s} ->
        s.creature_id == @veteran_overseer
      end)

    spec
  end

  defp veteran_zone do
    start_zone(
      scripts: [{:map, :all, Spawner, nil}, {:creature, [@veteran_overseer], Encounter, spec()}],
      instance: %{kind: :expedition, owner: nil, difficulty: 1, defeated: []}
    )
  end

  defp health_updates(packets, guid) do
    for {:server_entity_health_update, data} <- packets,
        {:ok, unit, r} <- [PacketReader.read_uint32(PacketReader.new(data))],
        unit == guid,
        {:ok, health, _} <- [PacketReader.read_uint32(r)],
        do: health
  end

  defp base_health_updates(packets, guid) do
    for {:server_entity_properties_update, data} <- packets,
        {:ok, unit, r} <- [PacketReader.read_uint32(PacketReader.new(data))],
        unit == guid,
        {:ok, n, r} <- [PacketReader.read_bits(r, 8)],
        {property, base, value} <- read_properties(r, n),
        property == @base_health,
        do: {base, value}
  end

  defp read_properties(_r, 0), do: []

  defp read_properties(r, n) do
    {:ok, property, r} = PacketReader.read_bits(r, 8)
    {:ok, base, r} = PacketReader.read_float32(r)
    {:ok, value, r} = PacketReader.read_float32(r)
    [{property, base, value} | read_properties(r, n - 1)]
  end

  # The client reads Health as a signed 32-bit integer.
  defp signed(n) when n >= 0x8000_0000, do: n - 0x1_0000_0000
  defp signed(n), do: n

  test "the veteran Life-Overseer is sent a health from its maximum down to zero, never below" do
    zone = veteran_zone()
    {x, y, z} = @boss_at
    player = enter_sturdy(zone, connection(), position: {x + 5.0, y, z})
    collect_packets(300)

    Instance.scripts(zone, {:signal_maps, :spawn, {@veteran_overseer, @boss_at, 50}})

    guid =
      eventually(
        fn ->
          case creatures_of(zone, @veteran_overseer, @boss_at, 5.0) do
            [c | _] -> c.entity.guid
            _ -> nil
          end
        end,
        3_000
      )

    assert guid, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"

    assert eventually(
             fn -> Instance.get_creature(zone, guid).entity.max_health == @tuned_health end,
             3_000
           )

    spawned = collect_packets(500)

    creature = Instance.get_creature(zone, guid)
    assert creature.entity.health == @tuned_health

    assert Enum.any?(spawned, &match?({:server_entity_create, _}, &1)),
           "the viewer is told of the boss"

    assert {@tuned_health / 1, @tuned_health / 1} in base_health_updates(spawned, guid)
    assert List.last(health_updates(spawned, guid)) == @tuned_health

    {:ok, :damaged, _} = damage(zone, guid, player, 1_000)
    hit = collect_packets(500)
    assert health_updates(hit, guid) == [@tuned_health - 1_000]
    assert Enum.all?(health_updates(hit, guid), &(signed(&1) > 0))

    {:ok, :killed, _} = damage(zone, guid, player, @tuned_health)
    dead = collect_packets(500)
    assert health_updates(dead, guid) |> Enum.map(&signed/1) |> Enum.all?(&(&1 >= 0))
    assert List.last(health_updates(dead, guid)) == 0
  end
end
