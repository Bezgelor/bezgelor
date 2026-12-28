defmodule BezgelorWorld.Housing.PowerGeneratorChallengeTest do
  @moduledoc """
  The Price of Clean Energy (challenge 1114) on the Power Generator (plug 187, #1020): whose it is and what counts, and the
  run itself through the real residence zone instance.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Housing.{Commands, PlugChallenges}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PriceOfCleanEnergy, as: Run
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{HousingPlugs, Instance, InstanceSupervisor}

  @open 625
  @plot 2
  @generator 187
  @challenge 1114
  @cell 1920
  @plot_socket 1852
  # The challenge's reward pane: its units.
  @reward_pane 12_233

  @creepoid 67_795
  @sleazoid 67_794
  @field 68_078
  # The suit's bar and its first button.
  @bar 1_578
  @boost 76_473

  describe "the challenge" do
    test "is the Power Generator's, unlocked on its plot alone" do
      assert PlugChallenges.plug(@challenge) == @generator
      assert PlugChallenges.challenges(@generator) == [@challenge]
      assert Challenge.info(@challenge).plug == @generator

      assert [%{creature_id: controls, opts: %{display_info: invisible}}] =
               PlugChallenges.layout(@cell)

      assert controls == Run.controls()
      assert invisible == PlugChallenges.invisible_display()
    end

    test "what counts is the waste brought to the intake, not a use of its units" do
      {s, _} = Challenge.plots_entered(%Challenge{}, MapSet.new([@challenge]), 0)
      {s, _} = Challenge.activate(s, @challenge, 0, %{force: true})
      assert s.active[@challenge]

      for id <- [Run.controls(), Run.suit_unit(), Run.charger(), @creepoid, @sleazoid],
          what <- [:activate, :kill] do
        {after_it, _} = Challenge.event(s, {what, id, [@reward_pane]}, 1)
        assert after_it.active[@challenge].count == 0, "#{what} of #{id}"
      end
    end

    test "every place is on a 1x1 plot and in the field, the wasteoids apart from each other and from the intake" do
      area = PlugChallenges.area(@plot_socket)
      middle = {0.0, 0.0, 0.0}

      for {_, at} <- Run.fixtures(),
          do: assert(PlugChallenges.inside?(area, PlugChallenges.place(at, area)))

      for {x, _, z} = at <- Run.spots() do
        assert abs(x) < 16.0 and abs(z) < 16.0
        assert flat(at, middle) < 19.7
        assert flat(at, Run.intake()) > Run.intake_reach()
      end

      for a <- Run.spots(),
          b <- Run.spots(),
          a != b,
          do: assert(Context.distance(a, b) > Run.reach())

      # (there is always a free place for the next one)
      assert length(Run.spots()) > Run.creepoids() + Run.sleazoids()

      # The suit is within a use of a player on the ground, and so is the charger on the roof.
      fixtures = Map.new(Run.fixtures())
      assert elem(fixtures[Run.suit_unit()], 1) < 1.0
      assert_in_delta elem(fixtures[Run.charger()], 1), 10.3, 1.6
    end

    test "the Jet Boost of the suit works in a residence, and nowhere else" do
      assert Prerequisite.met?(35_630, %{world_id: 1229})
      refute Prerequisite.met?(35_816, %{world_id: 1229})
      refute Prerequisite.met?(35_630, %{world_id: 870})
      assert Prerequisite.met?(35_816, %{world_id: 870})
    end
  end

  defp flat({x, _, z}, {x2, _, z2}), do: :math.sqrt((x - x2) ** 2 + (z - z2) ** 2)

  describe "a run" do
    setup [:residence]

    test "a no starts nothing, a yes starts it: the suit, the field and the wasteoids are there while it lasts",
         ctx do
      home = generator(ctx)
      assert wait_until(fn -> unlocked?(home) end, 3_000)
      answer(home, 0)
      Process.sleep(600)
      refute running(home)
      assert units(home, @field) == []

      start(home)
      assert panel?(630_074, :urgent)

      for {id, _} <- Run.fixtures(), do: assert(length(units(home, id)) == 1, "#{id}")
      assert length(units(home, @creepoid)) == Run.creepoids()
      assert length(units(home, @sleazoid)) == Run.sleazoids()

      # The suit that waits looks like one ("Hologram Spell").
      [suit] = units(home, Run.suit_unit())
      worn = for {_, aura} <- Map.get(suit, :auras, %{}), do: aura.spell4_id
      assert 76_579 in worn

      # They stand where the script says, one to a place.
      places = for at <- Run.spots(), do: PlugChallenges.place(at, home.area)

      at =
        for c <- wasteoids(home),
            do: Enum.find(places, &(Context.distance(&1, c.entity.position) < 0.2))

      assert Enum.all?(at) and Enum.uniq(at) == at

      clock_on(home, 600_000)
      assert wait_until(fn -> running(home) == nil end, 3_000)
      assert wait_until(fn -> wasteoids(home) == [] end, 2_000)
      for {id, _} <- Run.fixtures(), do: assert(units(home, id) == [], "#{id}")
    end

    test "the suit takes the waste, five stacks at most, and the intake counts them", ctx do
      home = ctx |> generator() |> start()
      suit_up(home)
      assert panel?(630_076)
      assert length(wasteoids(home)) == Run.creepoids() + Run.sleazoids()

      touch(home, @creepoid)
      assert wait_until(fn -> carried(home) == 1 end, 2_000)
      assert length(units(home, @creepoid)) == Run.creepoids() - 1

      touch(home, @sleazoid)
      assert wait_until(fn -> carried(home) == 4 end, 2_000)
      # "Up to three": only one more fits.
      touch(home, @sleazoid)
      assert wait_until(fn -> carried(home) == 5 end, 2_000)
      assert running(home).count == 0

      # With five one leaves the next alone.
      left = length(units(home, @creepoid))
      touch(home, @creepoid)
      Process.sleep(700)
      assert carried(home) == 5
      assert length(units(home, @creepoid)) >= left

      # Beside the intake is not in it.
      {x, y, z} = Run.intake()
      go(home, {x, 0.0, z})
      Process.sleep(600)
      assert carried(home) == 5
      go(home, {x, y, z})
      assert wait_until(fn -> running(home).count == 5 end, 2_000)
      assert carried(home) == 0
      assert suited?(home)
      assert panel?(632_713)

      # Nothing carried, nothing counted.
      Process.sleep(600)
      assert running(home).count == 5
      # Others come for those taken.
      assert wait_until(
               fn -> length(wasteoids(home)) == Run.creepoids() + Run.sleazoids() end,
               Run.return_ms() + 2_000
             )
    end

    test "without a suit a wasteoid burns; a suit lost takes its waste along, and so does the field's edge",
         ctx do
      home = ctx |> generator() |> start()
      full = player(home).health
      touch(home, @creepoid)
      assert wait_until(fn -> player(home).health < full end, 2_000)

      assert_in_delta player(home).health,
                      player(home).max_health * (1 - Run.harm()),
                      player(home).max_health * 0.1

      assert carried(home) == 0
      assert length(units(home, @creepoid)) == Run.creepoids() - 1

      slot = suit_up(home)
      touch(home, @creepoid)
      assert wait_until(fn -> carried(home) == 1 end, 2_000)
      assert press(home, slot, 1) == :cast
      assert wait_until(fn -> carried(home) == 0 end, 2_000)
      assert running(home).count == 0

      # (the button's own spell takes both; a suit whose minute is over leaves the waste to the script)
      go(home, {13.2, 0.1, 0.0})
      suit_up(home)
      touch(home, @creepoid)
      assert wait_until(fn -> carried(home) == 1 end, 2_000)
      run_out(home, Run.suit())
      assert wait_until(fn -> carried(home) == 0 end, 2_000)
      assert running(home).count == 0

      go(home, {13.2, 0.1, 0.0})
      suit_up(home)
      go(home, {Run.field_reach() + 1.0, 0.0, 0.0})
      assert wait_until(fn -> not suited?(home) end, 2_000)
    end

    test "the suit's Jet Boost takes its player up", ctx do
      home = ctx |> generator() |> start()
      slot = suit_up(home)
      assert press(home, slot, 0) == :cast
      # (its flames, for a second under the same condition as its jump)
      assert wait_until(fn -> Context.has_aura?(ctx(home), home.guid, @boost) end, 900)
    end

    test "the suit goes with the run", ctx do
      home = ctx |> generator() |> start()
      suit_up(home)
      touch(home, @creepoid)
      assert wait_until(fn -> carried(home) == 1 end, 2_000)
      clock_on(home, 600_000)
      assert wait_until(fn -> running(home) == nil end, 3_000)
      assert wait_until(fn -> not suited?(home) and carried(home) == 0 end, 2_000)
    end

    test "a plug taken away in the middle of a run takes all of it along, the suit too", ctx do
      home = ctx |> generator() |> start()
      suit_up(home)
      Commands.run(["unplug", "#{@plot}"], home.state)
      assert wait_until(fn -> units(home, Run.controls()) == [] end, 3_000)
      assert wait_until(fn -> wasteoids(home) == [] and units(home, @field) == [] end, 2_000)
      assert wait_until(fn -> not suited?(home) end, 2_000)
    end
  end

  # -- helpers ---------------------------------------------------------------------------------

  defp residence(_) do
    :ok = Challenge.warm()
    _ = BezgelorWorld.Faction.warm()
    {account, owner} = account_with_character(%{level: 20, world_id: @open})
    old = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 40)

    on_exit(fn ->
      if old,
        do: Application.put_env(:bezgelor_world, :housing_build_ms, old),
        else: Application.delete_env(:bezgelor_world, :housing_build_ms)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, owner: owner, state: state}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  # The owner at home, with a finished generator, at its Controls.
  defp generator(%{state: state, owner: owner}) do
    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, state)

    {_packets, state} = state |> enter_world() |> then(&Commands.run(["home"], &1))
    state = enter_world(state)
    {world, id} = key = state.session_data.zone_key
    {_, state} = Commands.run(["plug", "#{@plot}", "#{@generator}"], state)

    home = %{
      state: state,
      key: key,
      pid: GenServer.whereis(Instance.via_tuple(world, id)),
      guid: state.session_data.entity_guid
    }

    assert wait_until(fn -> units(home, Run.controls()) != [] end, 5_000)
    area = HousingPlugs.challenge_plots(:sys.get_state(home.pid))[@plot].area
    home = Map.put(home, :area, area)
    go(home, {12.5, 0.1, 2.2})
    home
  end

  defp start(home) do
    assert wait_until(fn -> unlocked?(home) end, 3_000)
    answer(home, 1)
    assert wait_until(fn -> running(home) != nil end, 3_000)

    assert wait_until(
             fn -> length(wasteoids(home)) == Run.creepoids() + Run.sleazoids() end,
             3_000
           )

    home
  end

  # The window of the Controls, opened and answered (1 yes, 0 no).
  defp answer(home, response) do
    [controls] = units(home, Run.controls())
    cast_id = open(home, controls.entity.guid, 4)
    Instance.client_side_interaction(home.key, home.guid, cast_id, 3)
    Instance.client_side_interaction(home.key, home.guid, cast_id, response)
  end

  # (a press during the global cooldown of the last one starts nothing: it is pressed again)
  defp open(_home, guid, 0), do: flunk("no ServerSpellStart at #{guid}")

  defp open(home, guid, tries) do
    Instance.activate_unit(home.key, home.guid, guid)
    start_at(guid) || open(home, guid, tries - 1)
  end

  defp start_at(guid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        case SpellPacketDecode.start(bin) do
          %{server_unique_id: id, primary_target_id: ^guid} -> id
          _ -> start_at(guid)
        end
    after
      1_000 -> nil
    end
  end

  # The suit put on by a use of the one that waits: the slot of its bar.
  defp suit_up(home, tries \\ 4) do
    [suit] = units(home, Run.suit_unit())
    {x, y, z} = suit.entity.position
    Instance.player_moved(home.key, home.guid, {x, y, z + 1.0}, nil)
    Instance.activate_unit(home.key, home.guid, suit.entity.guid)

    cond do
      worn?(home) -> bar_slot()
      tries > 1 -> suit_up(home, tries - 1)
      true -> flunk("the suit is not on")
    end
  end

  defp bar_slot do
    receive do
      {:"$gen_cast", {:send_packet, :server_show_action_bar, bin}} ->
        {:ok, slot, r} = PacketReader.read_bits(PacketReader.new(bin), 4)
        {:ok, set, _} = PacketReader.read_bits(r, 14)
        if set == @bar, do: slot, else: bar_slot()
    after
      1_000 -> flunk("the suit shows no bar")
    end
  end

  defp worn?(home),
    do: Enum.any?(1..40, fn _ -> suited?(home) or (Process.sleep(50) && false) end)

  # A button of the suit's bar, as the client presses it, at the player: 0 the Jet Boost, 1 "Remove Quantum-Custodial Suit".
  defp press(home, slot, index) do
    Instance.bar_button(home.key, home.guid, %{
      set: slot,
      index: index,
      target: home.guid,
      position: nil,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  # The time of a spell on the player is over.
  defp run_out(home, spell) do
    :sys.replace_state(home.pid, fn state ->
      update_in(state.player_info[home.guid].auras, fn auras ->
        Map.reject(auras, fn {_, aura} -> aura.spell4_id == spell end)
      end)
    end)
  end

  defp touch(home, creature_id) do
    [%{entity: %{position: at}} | _] = units(home, creature_id)
    Instance.player_moved(home.key, home.guid, at, nil)
  end

  defp go(home, offset),
    do: Instance.player_moved(home.key, home.guid, PlugChallenges.place(offset, home.area), nil)

  defp units(home, creature_id) do
    for %{entity: %{creature_id: ^creature_id}} = c <-
          BezgelorWorld.Zone.Creatures.list(:sys.get_state(home.pid).zone_creatures),
        c.ai.state != :dead,
        do: c
  end

  defp wasteoids(home), do: units(home, @creepoid) ++ units(home, @sleazoid)
  defp player(home), do: :sys.get_state(home.pid).entities[home.guid]

  defp ctx(home),
    do: %Context{z: :sys.get_state(home.pid), now: System.monotonic_time(:millisecond)}

  defp carried(home), do: Context.stacks(ctx(home), home.guid, Run.waste())
  defp suited?(home), do: Context.has_aura?(ctx(home), home.guid, Run.suit())
  defp running(home), do: Context.challenge(ctx(home), home.guid, @challenge)

  defp unlocked?(home),
    do:
      match?(
        %{challenges: %{records: %{@challenge => %{unlocked: true}}}},
        Instance.activity(home.key, {:player_challenges, home.guid})
      )

  defp clock_on(home, ms) do
    :sys.replace_state(home.pid, fn state ->
      update_in(
        state,
        [:player_challenges, home.guid, :challenges, Access.key(:active), @challenge, :deadline],
        &(&1 - ms)
      )
    end)
  end

  # Is line `text` shown in the story panel (`kind`) within a second?
  defp panel?(text, kind \\ :default) do
    {:ok, w} =
      kind
      |> ServerStoryPanelCustomShow.new(text)
      |> ServerStoryPanelCustomShow.write(PacketWriter.new())

    want = PacketWriter.to_binary(w)

    receive do
      {:"$gen_cast", {:send_packet, _opcode, ^want}} -> true
    after
      1_000 -> false
    end
  end
end
