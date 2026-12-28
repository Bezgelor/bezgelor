defmodule BezgelorWorld.Spell.CloneMimicTest do
  @moduledoc """
  GitHub #1258: the Stalker's Clone came out invisible. Its creature's only model is the
  InvisibleMan (Creature2DisplayInfo 21780): the clone wears its owner's look, which the client's
  MimicDisguise spell "Stalker - Clone - Mimic" (38974) copied and nothing cast. The summon now
  copies it (`Zone.Pets.mimic/2`), and every viewer gets it after the clone's create.
  """
  use BezgelorDb.DataCase
  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.Zone.{Instance, Pets}

  @pos {1000.0, 10.0, 1000.0}
  @clone 23_337
  @stalker 5

  test "only the copies of their owner mimic it" do
    info = %{character: %{id: 1, class: 5, race: 3, sex: 1, appearance: %{bones: [0.5, -0.25]}}}

    assert %{race: 3, sex: 1, bones: [0.5, -0.25], item_visuals: visuals} =
             Pets.mimic(35_141, info)

    assert is_list(visuals)
    assert %{race: 3} = Pets.mimic(54_285, info)
    assert %{race: 3} = Pets.mimic(52_897, info)
    # A bot (the Artillerybot) has a model of its own.
    assert Pets.mimic(42_682, info) == nil
  end

  test "a summoned clone shows its owner's race and sex to its viewers" do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, 1,
        position: @pos,
        health: 100_000,
        class: @stalker,
        level: 20,
        report: false
      )

    foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 100_000, level: 20)

    Instance.cast_spell(zone, player, %{spell4_base_id: @clone, target_id: foe, client_cast_id: 1})

    assert eventually(
             fn -> Map.get(zone_state(zone).player_info[player], :pets, %{}) != %{} end,
             3_000
           )

    [clone] = zone_state(zone).player_info[player].pets |> Map.keys()
    character = zone_state(zone).player_info[player].character
    creature = creature(zone, clone)
    assert %{race: race, sex: sex} = creature.mimic
    assert race == character.race and sex == character.sex

    [_create | rest] = CreatureView.packets_for(creature)
    assert {:server_entity_visual_update, data} = hd(rest)
    {:ok, update, _} = ServerEntityVisualUpdate.read(PacketReader.new(data))
    assert update.unit_id == clone
    assert {update.race, update.sex, update.display_info} == {race, sex, 0}
  end
end
