defmodule BezgelorWorld.Challenges.ToldOnceTest.Square do
  @moduledoc false
  use BezgelorWorld.Script

  # Two of the units `args` names and a unit nobody has to tell anything, all within 15 m of where the player enters.
  @impl true
  def on_add_to_map(%{type: :player}, ctx) do
    [
      {:spawn, args(ctx), {4.0, 0.0, 0.0}},
      {:spawn, args(ctx), {0.0, 0.0, 9.0}},
      {:spawn, 22_273, {-4.0, 0.0, 0.0}}
    ]
  end

  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Challenges.ToldOnceTest do
  @moduledoc """
  GitHub #4151: "Spread the Word" (challenge 709, Illium), "Tell Illium Citizens about Dominion Science", was finished by
  telling one citizen twelve times. Its spell 42382 and the Vigilant Bell 35155 of "Hear Ye, Hear Ye" (457) signal a
  unit only while its state is 0 (Prerequisite 9670): each citizen and each commoner counts once in a run.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 120_000

  test "the spells of two Ability challenges are for units that have not been told" do
    once =
      for %{id: id, challengeTypeEnum: 1} <- BezgelorData.Store.list(:challenges),
          Challenge.once_per_unit?(id),
          do: id

    assert Enum.sort(once) == [457, 709]
  end

  for {id, unit, faction} <- [{709, 40_582, 166}, {457, 31_431, 166}] do
    @id id
    @unit unit
    @faction faction

    test "challenge #{id}: the ability counts each unit once" do
      zone = start_zone(scripts: [{:map, :all, __MODULE__.Square, @unit}])
      info = Challenge.info(@id)

      guid =
        enter(zone, connection(),
          id: 79_000 + System.unique_integer([:positive]),
          position: {0.0, 0.0, 0.0},
          character: [level: 50, faction_id: @faction, world_zone_id: info.restriction_zone]
        )

      assert eventually(fn -> length(creatures_of(zone, @unit, {0.0, 0.0, 0.0})) == 2 end, 3_000)
      assert activity(zone, {:challenge, guid, :unlock, @id, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, @id, 1}) == :ok

      press(zone, guid, @id, 7)
      assert count(zone, guid, @id) == 1
      # The same two stand in range: the nearer one has heard it, so this one is for the other.
      press(zone, guid, @id, 8)
      assert count(zone, guid, @id) == 2
      # Nobody is left who has not heard it.
      press(zone, guid, @id, 9)
      assert count(zone, guid, @id) == 2

      # A new run: everybody listens again.
      assert activity(zone, {:challenge, guid, :abandon, @id, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, @id, 1}) == :ok
      press(zone, guid, @id, 10)
      assert count(zone, guid, @id) == 1
    end
  end

  # The press is cast, and its 3 s cooldown runs out.
  defp press(zone, guid, id, cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: Challenge.ability_spell(id),
      target_id: 0,
      client_cast_id: cast_id,
      confirm_cast: true
    })

    packets = collect_packets_for(3_400)

    assert for(
             {:server_spell_confirm_cast, data} <- packets,
             %{client_cast_id: ^cast_id} <- [SpellPacketDecode.confirm(data)],
             do: :cast
           ) == [:cast]
  end

  defp count(zone, guid, id),
    do: activity(zone, {:player_challenges, guid}).challenges.active[id].count
end
