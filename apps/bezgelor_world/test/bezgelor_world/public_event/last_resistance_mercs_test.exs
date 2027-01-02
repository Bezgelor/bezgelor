defmodule BezgelorWorld.PublicEvent.LastResistanceMercsTest do
  @moduledoc """
  The Last Resistance (public event 142, Crimson Isle): its eight Megatech Mercs (Creature2 31864) all came at once and went
  for the player, who is level 5 there. They come four and four now, the second four when two of the first are down
  (`at_count`), from three places the client's tables have beside the event. The real Crimson Isle (world 870) with the event's own definition, from its start to its end.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.PublicEvent.Definitions

  @contractor 31_895
  @merc 31_864
  @warbot 31_792
  @mercs 774
  # WorldLocation2 24600, 24601 and 24602.
  @places [{-7939.7, -1328.1}, {-7962.4, -1329.3}, {-7982.0, -1330.3}]

  for players <- [1, 5] do
    test "the Mercs come four and four, and the event is won (players: #{players})" do
      d = Definitions.get(142)
      zone = start_zone(world_id: 870, instance_id: 870_000 + System.unique_integer([:positive]), public_events: [d])
      {ax, ay, az} = d.anchor

      group =
        for n <- 1..unquote(players) do
          enter(zone, connection(), id: 8_700 + n, position: {ax + 2.0 + n, ay, az + 2.0}, character: [level: 5], health: 100_000_000)
        end

      # (everybody has a part in it: they take turns)
      down = fn units -> for {u, n} <- Enum.with_index(units), do: damage(zone, u.entity.guid, Enum.at(group, rem(n, length(group))), 100_000_000) end

      down.(standing(zone, @contractor, 5))

      first = standing(zone, @merc, 4)
      assert %{status: :active, count: 0} = objective(zone)
      [a, b | _] = first
      down.([a])
      assert eventually(fn -> objective(zone).count == 1 end, 2_000)
      Process.sleep(500)
      assert length(alive(zone, @merc)) == 3, "the others wait until two are down"

      down.([b])
      came_first = for u <- first, do: u.entity.guid
      second = zone |> standing(@merc, 6) |> Enum.reject(&(&1.entity.guid in came_first))
      assert length(second) == 4
      assert %{status: :active, count: 2} = objective(zone)

      # each group from all three places, and every one of them follows a player across the whole square
      for four <- [first, second] do
        assert Enum.all?(four, &(&1.leash_range == 70.0))
        from = for u <- four, {x, _, z} = u.spawn_position, do: Enum.find_index(@places, fn {px, pz} -> :math.sqrt((x - px) ** 2 + (z - pz) ** 2) < 2.0 end)
        assert from |> Enum.uniq() |> Enum.sort() == [0, 1, 2]
      end

      down.(alive(zone, @merc))
      assert eventually(fn -> objective(zone).status == :succeeded end, 2_000)
      assert objective(zone).count == 8
      Process.sleep(500)
      assert alive(zone, @merc) == [], "eight and no more"

      down.(standing(zone, @warbot, 1))
      assert eventually(fn -> match?(%{142 => %{status: :success}}, public_events(zone)) end, 4_000)
    end
  end

  defp objective(zone), do: Enum.find(public_events(zone)[142].objective_states, &(&1.id == @mercs))

  defp alive(zone, creature_id) do
    {x, y, z} = Definitions.get(142).anchor
    for c <- creatures_of(zone, creature_id, {x, y, z}, 80.0), c.entity.health > 0, do: Map.put(c, :spawn_position, c.ai.spawn_position)
  end

  defp standing(zone, creature_id, count) do
    units = eventually(fn -> with(units when length(units) >= count <- alive(zone, creature_id), do: units, else: (_ -> false)) end, 4_000)
    assert is_list(units) and length(units) == count, "#{count} of #{creature_id}: #{inspect(units && length(alive(zone, creature_id)))}"
    units
  end
end
