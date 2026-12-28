defmodule BezgelorWorld.Spell.BolsterPsiPointTest do
  @moduledoc """
  GitHub #2911: Bolster's tooltip (text 243895 and one per tier) says "If your Support Power is greater
  than your Assault Power generate a Psi Point", and no Psi Point ever came. The point is Spell4 87530
  ("Focus Point Add (1) - Caster - Combat Check"), whose cast prerequisite 43986 is the tooltip's rule:
  UnitProperty2 36 (SupportRating) greater than 35 (AssaultRating), in combat. No client row casts 87530
  and the evaluator had no rule for the prerequisite's type, 115.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DesignedLinks, PlayerProperties, Prerequisite}

  @bolster 19_031
  @tiers [32_821 | Enum.to_list(52_135..52_142)]
  @point 87_530
  @point_prerequisite 43_986
  @psi_points 6
  @assault 35
  @support 36

  @esper 0x2000_0001
  @ally 0x2000_0002

  defp player(guid, assault, support, in_combat?) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 5_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties:
        Map.merge(PlayerProperties.base(3, 50), %{@assault => assault, @support => support}),
      alive?: true,
      class: 3,
      vitals: %{15 => 1_000.0},
      abilities: [],
      action_set: [],
      auras: [],
      in_combat?: in_combat?
    }
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp run(_c, [], _unit, _world, acc), do: acc

  defp run(c, [{:schedule, delay, id} | rest], unit, world, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world)
    run(c, rest ++ more, unit, world, acc)
  end

  defp run(c, [action | rest], unit, world, acc), do: run(c, rest, unit, world, [action | acc])

  # What one cast of `spell4_id` does to Psi Points: `[{guid, amount}]`. The cast must have landed.
  defp psi_points(spell4_id, esper, target \\ @esper) do
    world = world([esper, player(@ally, 0.0, 0.0, true)])
    request = %{spell4_id: spell4_id, user_initiated: true, target_id: target}
    {c, actions} = Caster.cast(Caster.new(), request, esper, 0, world)
    all = run(c, actions, esper, world, [])

    assert Enum.any?(all, &match?({:apply_aura, ^target, %{spell4_id: ^spell4_id}}, &1)),
           "the cast of #{spell4_id} put nothing on its target"

    for {:modify_vital, guid, @psi_points, amount} <- all, do: {guid, amount}
  end

  describe "in combat" do
    test "Support Power above Assault Power gives one Psi Point" do
      assert psi_points(32_821, player(@esper, 1_000.0, 1_001.0, true)) == [{@esper, 1}]
    end

    test "Assault Power above Support Power gives none" do
      assert psi_points(32_821, player(@esper, 1_001.0, 1_000.0, true)) == []
    end

    test "equal powers give none" do
      assert psi_points(32_821, player(@esper, 1_000.0, 1_000.0, true)) == []
      assert psi_points(32_821, player(@esper, 0.0, 0.0, true)) == []
    end

    test "every tier gives it, and only with the greater Support Power" do
      for spell4_id <- @tiers do
        assert {:ok, %{base_spell_id: @bolster}} = Store.get(:spells, spell4_id)
        assert psi_points(spell4_id, player(@esper, 10.0, 20.0, true)) == [{@esper, 1}]
        assert psi_points(spell4_id, player(@esper, 20.0, 10.0, true)) == []
      end
    end

    test "the point is the caster's, not the healed ally's" do
      assert psi_points(32_821, player(@esper, 10.0, 20.0, true), @ally) == [{@esper, 1}]
    end
  end

  test "out of combat Bolster gives none, whatever the powers" do
    assert psi_points(32_821, player(@esper, 10.0, 20.0, false)) == []
  end

  test "the link is Bolster's alone" do
    esper = player(@esper, 10.0, 20.0, true)

    for spell4_id <- @tiers do
      {:ok, bolster} = Store.get(:spells, spell4_id)
      assert DesignedLinks.on_finish_if_met(bolster, esper) == [@point]
      assert @point in DesignedLinks.reachable(bolster)
    end

    # Telekinetic Strike, the Esper's builder, has its own Psi Point.
    {:ok, other} = Store.get(:spells, 32_893)
    assert DesignedLinks.on_finish_if_met(other, esper) == []
    refute @point in DesignedLinks.reachable(other)
  end

  describe "prerequisite type 115" do
    test "43986, the point's own, is Support Power above Assault Power in combat" do
      assert %{prerequisiteIdTargetCast: @point_prerequisite} = Store.get_spell4_casting(@point)

      assert {:ok, 0, [{{115, 3, @support, @assault}, true}, {{28, 1, 0, 0}, true}]} =
               Prerequisite.trace(@point_prerequisite, player(@esper, 1.0, 2.0, true))

      refute Prerequisite.met?(@point_prerequisite, player(@esper, 2.0, 1.0, true))
      refute Prerequisite.met?(@point_prerequisite, player(@esper, 2.0, 2.0, true))
      refute Prerequisite.met?(@point_prerequisite, player(@esper, 1.0, 2.0, false))
    end

    test "22156 and 22157 are the two orderings; neither holds for equal powers" do
      for {assault, support, over, under} <- [
            {2.0, 1.0, true, false},
            {1.0, 2.0, false, true},
            {1.0, 1.0, false, false}
          ] do
        unit = %{properties: %{@assault => assault, @support => support}}
        assert Prerequisite.met?(22_156, unit) == over
        assert Prerequisite.met?(22_157, unit) == under
      end
    end

    test "39856 (at most, 33 against 58) holds for equal values" do
      assert Prerequisite.met?(39_856, %{properties: %{33 => 5.0, 58 => 5.0}})
      assert Prerequisite.met?(39_856, %{properties: %{33 => 4.0, 58 => 5.0}})
      refute Prerequisite.met?(39_856, %{properties: %{33 => 6.0, 58 => 5.0}})
    end

    test "a property the unit does not list has its default" do
      assert Store.unit_property_default(@assault) == 0.0
      assert Prerequisite.met?(22_157, %{properties: %{@support => 0.5}})
      refute Prerequisite.met?(22_157, %{properties: %{}})
    end

    test "a unit without properties is not evaluated" do
      assert {:ok, 0, [{{115, 3, @support, @assault}, :unhandled}]} =
               Prerequisite.trace(22_157, %{})
    end
  end
end

defmodule BezgelorWorld.Spell.BolsterPsiPointZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @bolster 19_031
  @psi_points 6

  # An Esper with these ratings, fighting a creature unless `fight: false`, casts Bolster on itself; returns
  # its Psi Points once the cast has landed.
  defp psi_after_bolster(assault, support, opts \\ []) do
    {{world, instance} = zone, world_id} = start_zone()
    guid = enter_player(zone, 1, class: 3, level: 50, position: @pos, health: 1_000_000)

    if Keyword.get(opts, :fight, true) do
      mob = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 10_000_000, level: 50)
      # Telekinetic Strike hits the creature, which takes the Esper on.
      cast(zone, guid, {:spell4, 32_893}, mob, 1)
      eventually(fn -> in_combat?(zone, guid) end, 5_000, "never entered combat")
      Process.sleep(1_500)
    end

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[guid], fn info ->
        %{
          info
          | properties: Map.merge(info.properties, %{35 => assault, 36 => support}),
            vitals: Map.put(info.vitals, @psi_points, 0)
        }
      end)
    end)

    cast(zone, guid, @bolster, guid, 2)
    eventually(fn -> bolstered?(zone, guid) end, 5_000, "Bolster never landed")
    Process.sleep(200)
    assert in_combat?(zone, guid) == Keyword.get(opts, :fight, true)
    zone_state(zone).player_info[guid].vitals[@psi_points]
  end

  defp in_combat?(zone, guid), do: MapSet.member?(zone_state(zone).players_in_combat, guid)

  defp bolstered?(zone, guid),
    do:
      Enum.any?(zone_state(zone).player_info[guid][:auras] || %{}, fn {_, aura} ->
        aura.spell4_id == 32_821
      end)

  test "in a zone: one Psi Point with the greater Support Power" do
    assert psi_after_bolster(1_000.0, 2_000.0) == 1
  end

  test "in a zone: none with the greater Assault Power" do
    assert psi_after_bolster(2_000.0, 1_000.0) == 0
  end

  test "in a zone: none with equal powers" do
    assert psi_after_bolster(2_000.0, 2_000.0) == 0
  end

  test "in a zone: none out of combat" do
    assert psi_after_bolster(1_000.0, 2_000.0, fight: false) == 0
  end
end
