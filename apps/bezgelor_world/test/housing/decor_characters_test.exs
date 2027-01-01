defmodule BezgelorWorld.Housing.DecorCharactersTest do
  @moduledoc """
  The decor that is a person with something to say: Artemis Zin, Dorian Walker, Judge Kain and the others, and the
  legionnaires and troopers of both sides. The client says the lines of a unit's GossipSet itself, at random, when the
  player is near (as for the people of the zones and for the turret of the Storage Unit): no message of ours carries
  them. What it needs is the unit, sent as the creature that has the set, seen, alive and no enemy.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Housing.Props
  alias BezgelorWorld.Zone.{Creatures, HousingProps}

  # HousingDecorInfo rows, by the GossipSet their creature has: Artemis Zin; Dorian Walker; Durek Stonebreaker and the
  # eight Exile troopers; Kezrek Warbringer and the seven Dominion legionnaires; Corrigan Doon; Judge Kain; Avra Darkos;
  # Axis Pheydra (two rows).
  @speakers %{
    2056 => [3194],
    2057 => [3195],
    2086 => [3220, 3252, 3253, 3254, 3255, 3256, 3257, 3258, 3259],
    2087 => [3219, 3248, 3249, 3250, 3251, 3260, 3261, 3262],
    2088 => [3299],
    2089 => [3298],
    2099 => [3494],
    2100 => [3495, 3496]
  }

  # Creature2DisplayInfo: the invisible man. Stats: health, StandState.
  @invisible_man 21_780
  @stat_health 0
  @friendly_to_all 219

  test "they are all the decor there is with a GossipSet, and every set has lines" do
    sets =
      for %{creature2IdActiveProp: c} = d <- Data.decor_list(),
          c > 0,
          set = gossip_set(c),
          set > 0,
          do: {set, d.id}

    assert Enum.group_by(sets, &elem(&1, 0), &elem(&1, 1))
           |> Map.new(fn {k, v} -> {k, Enum.sort(v)} end) == @speakers

    for {set, _} <- @speakers,
        do: assert(length(Store.get_gossip_entries_for_set(set)) >= 13, "set #{set}")
  end

  test "each stands in the home as itself, seen, alive and friendly" do
    infos = @speakers |> Map.values() |> List.flatten()
    state = home(infos)

    for {info, id} <- Enum.with_index(infos, 1) do
      creature = Data.decor(info).creature2IdActiveProp
      packet = create(state, id)
      assert packet.creature_id == creature, "decor #{info}"

      assert packet.display_info == Props.display_info(creature),
             "decor #{info} does not have its own looks"

      assert packet.display_info not in [0, @invisible_man], "decor #{info} is not seen"
      # NonPlayer, as Creature2 has it: the kind of unit the people of the zones are.
      assert packet.entity_type == 0, "decor #{info}"
      assert packet.faction1 == @friendly_to_all, "decor #{info}"

      assert {_, _, health} = List.keyfind(packet.stats, @stat_health, 0),
             "decor #{info} is sent with no health"

      assert health > 0, "decor #{info} is dead"
    end
  end

  defp gossip_set(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, row} -> Map.get(row, :gossipSetId) || 0
      _ -> 0
    end
  end

  defp home(infos) do
    decor =
      for {info, id} <- Enum.with_index(infos, 1), into: %{} do
        {id,
         %{
           id: id,
           decor_info_id: info,
           decor_type: 4,
           hook_index: 0,
           plot_index: 0x7FFF_FFFF,
           scale: 1.0,
           position: {id * 1.0, 0.0, 2.0},
           rotation: {0.0, 0.0, 0.0, 1.0},
           parent_id: 0,
           colour_shift: 0
         }}
      end

    HousingProps.reconcile(%{
      housing: %{residence: %{id: 7, property_info_id: 35, decor: decor}},
      zone_creatures: Creatures.new(1229),
      player_info: %{}
    })
  end

  defp create(state, decor_id) do
    state.zone_creatures.creatures[HousingProps.unit_of(state, decor_id)]
    |> Creatures.view_state()
    |> ServerEntityCreate.from_creature()
  end
end
