defmodule BezgelorWorld.Spell.FlameBurstCritTest do
  @moduledoc """
  Reports 1354, 1469, 1588, 1635 (1.1.3): the Spellslinger's Flame Burst never becomes usable after a critical
  hit.

  Client data: Flame Burst (Spell4Base 30666, Spell4 46690 and its tiers) has the cast prerequisite 29143, type 50
  with value 69706: the caster must be under "Spellslinger - Flame Burst - Crit Fluff" (69706, a 5 s aura). The
  client checks it and lights the ability only while the Fluff is on the player (as it does Breaching Strikes'
  22726, crit_procs_test.exs). The only grant of 69706 to a Spellslinger is the class's "On Start" passive
  "Spellslinger - On Start - Base" (69704): its Proc row 175756 gives 69706 on a critical (trigger 145) by a
  direct-damage spell (selector 2, group 333), while Flame Burst is on the action set (holder condition 31497,
  type 221, 30666). (The other grant, Spell4Effects 135027, is the Multi-Burst AMP's trigger-251 row.) The server
  casts the On Start passives of the Warrior, Engineer and Medic only (`Zone.SpecHooks`), so no Spellslinger ever
  got the Fluff.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Spell.{Auras, Caster, Prerequisite, Procs}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, SpecHooks}

  @on_start 69_704
  @crit_fluff 69_706
  @flame_burst_base 30_666
  @flame_burst 46_690
  @cast_prerequisite 29_143
  @holder_condition 31_497

  @guid EntityId.player(9_301)
  @id 9_301
  @pos {1000.0, 10.0, 1000.0}

  describe "the client data" do
    test "Flame Burst asks for the Crit Fluff, and the Spellslinger's On Start passive gives it on a critical" do
      assert {:ok, %{prerequisiteTypeId0: 50, value0: @crit_fluff}} =
               Store.get_prerequisite(@cast_prerequisite)

      refute Prerequisite.met?(@cast_prerequisite, %{auras: []})
      assert Prerequisite.met?(@cast_prerequisite, %{auras: [@crit_fluff]})

      assert {:ok, %{prerequisiteTypeId0: 221, objectId0: @flame_burst_base}} =
               Store.get_prerequisite(@holder_condition)

      assert {:ok, %{base_spell_id: @flame_burst_base}} = Store.get(:spells, @flame_burst)
    end
  end

  describe "a Spellslinger" do
    setup do
      Application.put_env(:bezgelor_world, :ability_store, :memory)
      Application.put_env(:bezgelor_world, :innate_passives, true)
      Persistence.reset(@id)
      Wallet.set_memory(@id, 0)
      world_id = 961_000 + System.unique_integer([:positive])
      {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

      on_exit(fn ->
        Application.put_env(:bezgelor_world, :innate_passives, false)
        InstanceSupervisor.stop_instance(world_id, 1)
        Persistence.reset(@id)
      end)

      {:ok, zone: {world_id, 1}, pid: pid}
    end

    test "enters with the class's On Start passive and its crit proc for the Crit Fluff", %{
      zone: zone,
      pid: pid
    } do
      enter(zone, 7)
      settle(pid)

      assert @on_start in aura_spells(pid)

      assert Enum.any?(Map.values(auras(pid)), fn
               %{spell4_id: @on_start, proc: %{trigger: 145, spell4_id: @crit_fluff}} -> true
               _ -> false
             end)
    end

    test "control: a Warrior still enters with its own On Start passive, not the Spellslinger's",
         %{
           zone: zone,
           pid: pid
         } do
      enter(zone, 1)
      settle(pid)
      assert 46_707 in aura_spells(pid)
      refute @on_start in aura_spells(pid)
    end
  end

  test "the passive's crit proc casts the Crit Fluff, which lights Flame Burst for 5 s" do
    me = spellslinger()

    {c, actions} =
      Caster.cast(Caster.new(), %{spell4_id: @on_start, user_initiated: false}, me, 0)

    {_c, actions} = run(c, actions, me, actions)

    procs =
      for {:apply_aura, guid, %{proc: %{trigger: 145}} = aura} <- actions,
          guid == me.guid,
          do: aura

    assert [%{proc: %{spell4_id: @crit_fluff}}] = procs

    {auras, _} =
      Enum.reduce(procs, {%{}, []}, fn aura, {auras, _} -> Auras.add(auras, aura, 0) end)

    # A critical of one of the Spellslinger's direct-damage spells (group 333) sets it off.
    [source | _] =
      Enum.filter([43_468, 43_498, 43_499, 34_718], &(333 in Store.get_spell4_groups(&1)))

    {_auras, _events, casts} =
      Procs.fire(auras, :dealt_crit, me.guid, 9, 0, source: %{spell4_id: source})

    assert [{_, %{spell4_id: @crit_fluff, user_initiated: false}}] = casts

    {c, actions} =
      Caster.cast(Caster.new(), %{spell4_id: @crit_fluff, user_initiated: false}, me, 0)

    {_c, actions} = run(c, actions, me, actions)

    assert [%{spell4_id: @crit_fluff, duration: 5_000}] =
             for({:apply_aura, guid, aura} <- actions, guid == me.guid, do: aura)
  end

  test "the Spellslinger's On Start passive is cast; the Crit Fluff it gives is not one (control)" do
    assert SpecHooks.class_start_passive?(@on_start)
    refute SpecHooks.class_start_passive?(@crit_fluff)
  end

  defp spellslinger do
    %{
      guid: 0x2000_0002,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 10,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      class: 7,
      vitals: %{},
      abilities: [],
      action_set: [@flame_burst_base],
      auras: []
    }
  end

  defp world do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
      random: fn _, _ -> 1 end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  defp run(c, [], _unit, acc), do: {c, acc}

  defp run(c, [{:schedule, delay, id} | rest], unit, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world())
    run(c, rest ++ more, unit, acc ++ more)
  end

  defp run(c, [_ | rest], unit, acc), do: run(c, rest, unit, acc)

  defp connection do
    spawn_link(fn ->
      loop = fn loop ->
        receive do
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, class) do
    player = %Entity{
      guid: @guid,
      type: :player,
      name: "Slinger",
      level: 15,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 1000,
      max_health: 1000
    }

    character = %{
      id: @id,
      name: "Slinger",
      race: 1,
      sex: 0,
      class: class,
      level: 15,
      faction_id: 167
    }

    :ok = Instance.enter(zone, player, character, connection())
  end

  defp settle(pid) do
    :sys.get_state(pid)
    Process.sleep(60)
    :sys.get_state(pid)
  end

  defp auras(pid), do: Map.get(:sys.get_state(pid).player_info[@guid], :auras, %{})
  defp aura_spells(pid), do: auras(pid) |> Map.values() |> Enum.map(& &1.spell4_id)
end
