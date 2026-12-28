defmodule BezgelorWorld.Spell.MentalBoonZoneTest do
  @moduledoc """
  Mental Boon in a running zone: its 12 ticks heal the Esper and a hurt party member, and Nimble is on both while
  they last (GitHub #2911, #1124). `MentalBoonTest` has the amounts and the tiers.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Zone.Instance

  @esper_id 47_411
  @ally_id 47_412
  @far_id 47_413
  @mental_boon 33_257
  @five_point_heal 36_625

  test "the Esper and a hurt party member are healed on every tick, and hold Nimble" do
    {{world, instance} = zone, _} = start_zone()
    esper = enter_player(zone, @esper_id, class: 3, level: 50)
    ally = enter_player(zone, @ally_id, level: 50, position: {1002.0, 10.0, 1000.0})
    far = enter_player(zone, @far_id, level: 50, position: {1040.0, 10.0, 1000.0})

    Groups.sync()
    assert {:ok, group} = Groups.form_group([@esper_id, @ally_id], @esper_id)

    on_exit(fn ->
      Groups.leave_group(@ally_id, group)
      Groups.leave_group(@esper_id, group)
      Groups.sync()
    end)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[esper][:vitals], &Map.put(&1 || %{}, 6, 5.0))
    end)

    for guid <- [esper, ally, far], do: set_player_health(zone, guid, 1_000)
    cast(zone, esper, {:spell4, @mental_boon})

    for guid <- [esper, ally] do
      eventually(
        fn ->
          Enum.any?(
            Instance.spell_state(zone, guid)[:auras] || [],
            &(&1.spell4_id == @five_point_heal)
          )
        end,
        3_000,
        "Mental Boon did not put Nimble on #{guid}"
      )
    end

    collect(6_500)

    # The player out of the 15 m gains only what health regeneration gives. The 12 heals come on top of that, each at
    # least 95% of 4.76 x level 50 (226, Support Power left out); a step of regeneration (200) may fall between the reads.
    regenerated = player(zone, far).health

    for guid <- [esper, ally],
        do: assert(player(zone, guid).health - regenerated >= 12 * 226 - 200)

    refute Enum.any?(
             Instance.spell_state(zone, far)[:auras] || [],
             &(&1.spell4_id == @five_point_heal)
           )

    refute Enum.any?(
             Instance.spell_state(zone, esper)[:auras] || [],
             &(&1.spell4_id == @five_point_heal)
           )
  end
end
