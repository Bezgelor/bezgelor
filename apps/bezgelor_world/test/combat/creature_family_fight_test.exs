defmodule BezgelorWorld.Combat.CreatureFamilyFightTest do
  @moduledoc """
  A creature fights with the attack `CreatureCombat.auto_attacks/2` names for the model it is drawn with, from its first
  swing on, and the two that have an attack of their own or none are asked first: an Engineer's bot or a figment
  (`pet_attack`) and a training dummy.

  Like `CreatureFamilyAttackTest` it needs the creature attack tables extracted since the families were named.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Scripts.Housing.BlastedLandscape
  alias BezgelorWorld.Zone.CreatureCombat

  @exile 167
  @player 10
  @frizlet [6909, 6910]
  @fraz [56_980, 56_981]
  @warbot [24_626, 24_627]

  # A creature in a fight with a player 1 m from it.
  defp fighting(creature_id, display, faction, extra \\ %{}, spawn_extra \\ %{}) do
    ai = AI.new({0.0, 0.0, 0.0}, wander_enabled: false)

    %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: creature_id,
        display_info: display,
        faction: faction,
        level: 20,
        position: {0.0, 0.0, 0.0},
        health: 1000,
        max_health: 1000
      },
      ai: AI.enter_combat(ai, @player),
      spawn_def: Map.merge(%{faction1: faction, faction2: faction, entity_type: 0}, spawn_extra)
    }
    |> Map.merge(extra)
    |> CreatureCombat.entered_combat({0.0, 0.0, 0.0})
  end

  defp player do
    %{
      @player => %{
        position: {1.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: @exile,
        level: 20,
        alive?: true,
        connection: nil
      }
    }
  end

  test "the first swing of a fight is the family's own, and the second its other one" do
    # Energy Worm: a Fraz, with the claws of the humanoids before
    c = fighting(50_558, 21_753, 978)
    assert c.profile.attacks == @fraz

    now = 100_000
    {c, casts} = CreatureCombat.tick(c, player(), now)
    assert [{1, %{spell4_id: 56_980, target_id: @player}}] = casts
    {_c, casts} = CreatureCombat.tick(c, player(), now + c.profile.interval)
    assert [{1, %{spell4_id: 56_981, target_id: @player}}] = casts
  end

  test "the fight and auto_attacks/2 name the same attacks for a creature drawn with another model" do
    # Levian Longsnout, Venombite Hatchling; Toxic Frizlet has its own family's model
    for {id, display, faction, attacks} <- [
          {50_812, 29_744, 174, [6961]},
          {24_051, 21_687, 538, [6651, 6652]},
          {23_302, 21_852, 833, @frizlet}
        ] do
      assert CreatureCombat.auto_attacks(id, display) == attacks, "creature #{id}"
      assert fighting(id, display, faction).profile.attacks == attacks, "creature #{id}'s fight"
    end
  end

  test "the Coldburrow Xenobreeder and the Mindbreak Spotter keep the attack they had, with its hits and its reach" do
    # The Skug's and the shared claws, not the Skeech's 3824 and the Probebot's 65736 of the models they are drawn with.
    for {id, display, attacks} <- [{36_884, 24_656, [33_249, 33_250]}, {41_503, 24_688, [2605, 2607]}] do
      assert Store.get_display_auto_attack(display) not in attacks
      assert CreatureCombat.auto_attacks(id, display) == attacks, "creature #{id}"

      profile = fighting(id, display, 218).profile
      assert profile.attacks == attacks, "creature #{id}'s fight"
      assert profile.range == 5.0
    end
  end

  test "a creature with no model info takes it from its display, or from the first of its display group" do
    # Ravenous Fraz
    assert {:ok, %{model_info_id: 0}} = Store.get(:creatures, 27_374)
    for display <- [22_875, 0], do: assert(fighting(27_374, display, 1227).profile.attacks == @fraz)
  end

  test "an own attack and a training dummy's none come before the model's" do
    # (the Energy Worm again, whose model has an attack)
    assert hd(fighting(50_558, 21_753, 978, %{pet_attack: 4040}).profile.attacks) == 4040

    dummy = fighting(50_558, 21_753, 978, %{}, %{training_dummy: true}).profile
    assert dummy.attacks == [] and dummy.spell4_id == nil
    refute dummy.object?
  end

  test "the Warbots of both sides of the Blasted Landscape's sixth wave shoot from the same range" do
    for beacon <- BlastedLandscape.beacons() do
      [warbot] = beacon |> BlastedLandscape.waves() |> List.last()
      {:ok, %{display_group_id: group}} = Store.get(:creatures, warbot)
      profile = fighting(warbot, Store.display_info_for_group(group), 218).profile
      assert profile.attacks == @warbot, "beacon #{beacon}"
      assert profile.range == 15.0
    end
  end
end
