defmodule BezgelorWorld.Quest.FallenStarsTest do
  @moduledoc """
  "Fallen Stars" (9621 for the Exiles, 9618 for the Dominion, The Defile, GitHub #3061): the singers and the three who may lead the band stand in the world, a
  freed singer thanks the player and runs, and the hand-in plays the closing scene with the lead the player chose, after
  which the band is on the camp's stage (`BezgelorWorld.Scripts.FallenStars`, `BezgelorWorld.Cinematic.FallenStars`).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorCore.Spline
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.FallenStars, as: Scene
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @sides [
    %{
      quest: 9621,
      faction: 167,
      race: 1,
      giver: 65_121,
      # step, who is caught, who thanks, their line
      caught: [
        {0, 69_694, 65_052, 612_677},
        {1, 69_693, 65_053, 612_678},
        {2, 65_054, 65_055, 612_680}
      ],
      desynced: {65_056, 612_679},
      dead: 65_057,
      # who may lead => their answer, the scene's creature, the text that names them
      leads: %{
        65_070 => {613_008, 65_071, 615_441},
        65_072 => {613_007, 65_073, 615_439},
        65_074 => {613_011, 65_075, 615_442}
      },
      chorus: 65_063
    },
    %{
      quest: 9618,
      faction: 166,
      race: 1,
      giver: 63_494,
      caught: [
        {0, 63_555, 63_566, 609_767},
        {1, 64_847, 63_577, 609_904},
        {2, 64_870, 64_871, 609_909}
      ],
      desynced: {64_887, 611_257},
      dead: 63_616,
      leads: %{
        63_620 => {595_836, 63_630, 614_832},
        64_909 => {611_461, 64_912, 614_831},
        64_914 => {611_462, 64_910, 614_828}
      },
      chorus: 63_629
    }
  ]

  @fireworks 65_307
  @music [77_337, 77_578, 77_579]
  # The leads whose music a recording has: Morgano, Nicette, Ravar.
  @recorded %{65_070 => 77_578, 65_072 => 77_337, 63_620 => 77_578}
  @cinematic_ended 3
  # WorldLocation2 46989
  @sticky_marker {4615.161, -943.983, -4430.596}
  # How long a test waits for what has to come (ms). Only one that fails waits that long.
  @patience 30_000

  # One zone for the module: world 1061 takes a while to load. Each test has a player of its own.
  setup_all do
    {:ok,
     zone:
       start_zone(
         world_id: 1061,
         instance_id: 890_000 + System.unique_integer([:positive]),
         scripts:
           for({module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}),
         load_timeout: 120_000
       )}
  end

  for side <- @sides do
    describe "quest #{side.quest}" do
      setup %{zone: zone} do
        id = 93_000 + 10 * System.unique_integer([:positive])
        on_exit(fn -> MemoryStore.reset(id) end)
        {:ok, %{id: id, zone: zone, side: unquote(Macro.escape(side))}}
      end

      test "a freed singer thanks the player who freed them, and runs off", c do
        for {step, caught, freed, line} <- c.side.caught do
          c = at_step(c, step, caught)
          use_unit(c, caught)
          assert eventually(fn -> mine(c, freed) != [] end, @patience)
          [singer] = mine(c, freed)
          at = singer.entity.position
          assert distance(at, c.at) < 6.0
          player = c.guid

          assert_action(
            c.zone,
            {:say, {:spawned, {:freed, {^player, _, ^step}}}, {:line, ^line}},
            @patience
          )

          # (read from the script's log, not from a look at them on the way)
          assert eventually(
                   fn -> Enum.any?(runs(c, step), &(distance(&1, at) > 25)) end,
                   @patience
                 )

          assert eventually(fn -> mine(c, freed) == [] end, @patience)
          Instance.leave(c.zone, c.guid)
        end

        assert script_errors(c.zone) == []
      end

      test "the Desynced Singer goes round, stops to thank the player and stays, as the dead lead does",
           c do
        {desynced, line} = c.side.desynced
        c = at_step(c, 3, desynced)
        unit = unit(c, desynced)
        assert %{spline_id: 20_835, mode: 2} = unit.ai.patrol_spline
        guid = unit.entity.guid
        CreatureViewers.add(guid, c.client)

        # (A zone that has just loaded has not sent her on her round yet: then she has no way she was walking.)
        assert eventually(fn -> unit(c, desynced).ai.state == :patrol end, @patience)
        use_unit(c, desynced)
        assert eventually(fn -> objectives(c) |> Enum.at(3) == 1 end, @patience)
        assert_action(c.zone, {:say, ^guid, {:line, ^line}}, @patience)

        # She stands where she was spoken with, and walks on after it.
        paused = unit(c, desynced)
        there = paused.entity.position
        assert paused.ai.state == :idle

        # Who comes near meanwhile sees her look the way she was walking.
        {x, _, z} = there

        {ax, _, az} =
          Spline.position_at(paused.ai.patrol_spline, paused.ai.patrol_spline_elapsed + 200)

        {yaw, _, _} = paused.entity.rotation
        far = :math.sqrt((ax - x) * (ax - x) + (az - z) * (az - z))
        assert far > 0.3
        assert_in_delta -:math.sin(yaw), (ax - x) / far, 0.05
        assert_in_delta -:math.cos(yaw), (az - z) / far, 0.05

        Process.sleep(1_500)
        assert unit(c, desynced).entity.position == there
        assert eventually(fn -> unit(c, desynced).entity.position != there end, @patience)
        assert_stays(c, guid)

        Instance.leave(c.zone, c.guid)
        c = at_step(c, 4, c.side.dead)
        dead = unit(c, c.side.dead).entity.guid
        CreatureViewers.add(dead, c.client)
        use_unit(c, c.side.dead)
        assert eventually(fn -> objectives(c) |> Enum.at(4) == 1 end, @patience)
        assert_stays(c, dead)
      end

      test "only the use that counts stops the Desynced Singer, none before her step and none after it",
           c do
        {desynced, _line} = c.side.desynced
        walking = fn -> unit(c, desynced).ai.state == :patrol end

        early = at_step(c, 1, desynced)
        assert eventually(walking, @patience)
        press(early, desynced)
        assert walking.()
        Instance.leave(c.zone, early.guid)

        c = at_step(player(c, 1), 3, desynced)
        assert eventually(walking, @patience)
        use_unit(c, desynced)
        assert eventually(fn -> objectives(c) |> Enum.at(3) == 1 end, @patience)
        assert unit(c, desynced).ai.state == :idle
        assert eventually(walking, @patience)
        press(c, desynced)
        assert walking.()
        Instance.leave(c.zone, c.guid)
        assert script_errors(c.zone) == []
      end

      test "the closing scene and the concert have the lead the player chose, also after a relog",
           c do
        for {lead, {answer, on_stage, _text}} <- c.side.leads do
          c = at_step(c, 5, lead)
          unit = unit(c, lead).entity.guid
          Instance.entity_interact(c.zone, c.guid, unit)
          assert eventually(fn -> state(c) == 2 end, @patience), "the quest is not achieved"
          assert_action(c.zone, {:say, ^unit, {:line, ^answer}}, @patience)

          Instance.leave(c.zone, c.guid)
          c = come(c, c.side.giver)
          Instance.quest_complete(c.zone, c.guid, c.side.quest, 0, false)
          player = c.guid
          module = Scene.module(lead)
          assert_action(c.zone, {:cinematic, ^player, ^module}, @patience)
          giver = unit(c, c.side.giver).entity.guid
          assert eventually(fn -> giver in Instance.hidden_units(c.zone, player) end, @patience)

          # The lead's music plays from the scene's start on, into the concert.
          # (The giver stands by the stage: until then they may have the piece of the band before.)
          put_on = fn -> for {:apply_aura, piece} <- music_changes(c, module), do: piece end
          assert eventually(fn -> put_on.() != [] end, @patience)
          [music] = put_on.()
          assert music == Map.get(@recorded, lead, music)
          assert eventually(fn -> music(c) == [music] end, @patience)
          # (The stage is the last show's until this player's scene is over.)
          Instance.cinematic_state(c.zone, player, @cinematic_ended)
          assert eventually(fn -> length(near(c, on_stage)) == 1 end, @patience)
          assert length(near(c, c.side.chorus)) == 4
          assert length(near(c, @fireworks)) == 3

          for {other, _} <- Map.delete(c.side.leads, lead),
              do: assert(near(c, Scene.lead(other)) == [])

          refute giver in Instance.hidden_units(c.zone, player)
          # (The music is looked at every second.)
          Process.sleep(1_500)
          # (The piece of the band before, if the player had it, comes off, twice.)
          changes = music_changes(c, module)

          assert Enum.reject(
                   changes,
                   &(match?({:remove_aura, _}, &1) and &1 != {:remove_aura, music})
                 ) == [apply_aura: music]

          assert music(c) == [music]

          # A passer-by hears the band by its stage, until they walk away.
          passer = player(c, 5)
          MemoryStore.reset(passer.id)
          near = come(passer, c.side.giver)
          assert eventually(fn -> music(near) == [music] end, @patience)
          away = unit(c, c.side.dead).entity.position
          Instance.player_moved(c.zone, near.guid, away, nil)
          assert eventually(fn -> music(near) == [] end, @patience)
          Instance.leave(c.zone, near.guid)
          Instance.leave(c.zone, player)
        end

        assert script_errors(c.zone) == []
      end

      test "music taken off before it has landed does not stay", c do
        lead = hd(Map.keys(c.side.leads))
        end_scene(handed_in(c, lead))
        [one, two] = for n <- 1..2, do: ready(player(c, n), lead)

        passer = player(c, 4)
        MemoryStore.reset(passer.id)
        passer = come(passer, c.side.dead)
        stage = unit(c, c.side.giver).entity.position

        # Each hand-in is a look at who hears the band: one while they stand by the stage, one after they left.
        Instance.player_moved(c.zone, passer.guid, stage, nil)
        hand_in(one)
        Instance.player_moved(c.zone, passer.guid, passer.at, nil)
        hand_in(two)

        assert eventually(fn -> length(music_actions(passer)) >= 2 end, @patience)
        assert [{:apply_aura, piece}, {:remove_aura, piece} | _] = music_actions(passer)
        # (The music is looked at every second.)
        Process.sleep(2_500)
        assert music(passer) == []
      end

      test "a band that plays already is out of view during a player's own scene, and back after it",
           c do
        [first, second | _] = Map.keys(c.side.leads)
        one = handed_in(c, first)
        end_scene(one)
        assert eventually(fn -> length(near(one, Scene.lead(first))) == 1 end, @patience)
        band = band(one)
        assert length(band) == 4

        # Another lead: the band is out of this player's view alone.
        two = handed_in(player(c, 1), second)
        assert eventually(fn -> band -- hidden(two) == [] end, @patience)
        assert band -- hidden(one) == band

        # The lead who is on already: the same band is there after the scene.
        three = handed_in(player(c, 2), first)
        assert eventually(fn -> band -- hidden(three) == [] end, @patience)
        end_scene(three)
        assert eventually(fn -> band -- hidden(three) == band end, @patience)
        assert band(three) == band

        # A band that comes on while somebody sits in their own scene is not seen by them. (The timer that takes the
        # giver out of their view takes the band that is on then: it has to be over.)
        four = handed_in(player(c, 3), first)
        giver = unit(c, c.side.giver).entity.guid
        assert eventually(fn -> giver in hidden(four) end, @patience)
        end_scene(two)
        assert eventually(fn -> length(near(two, Scene.lead(second))) == 1 end, @patience)
        assert near(two, Scene.lead(first)) == []
        new = band(two)
        assert length(new) == 4
        assert new -- band == new
        assert new -- hidden(four) == []
        assert new -- hidden(two) == new
      end

      test "the closing scene names the lead it has, over the player's copy in the crowd", c do
        for {lead, {_answer, on_stage, text}} <- c.side.leads do
          viewer = %{guid: 1, position: {0.0, 0.0, 0.0}, faction: c.side.faction}
          scene = Scene.module(lead).build(viewer)

          assert %{cinematic_id: 133, duration: 54_800} = scene
          assert %{delay: 38_000} = Cinematic.get_actor(scene, on_stage)
          assert Cinematic.get_actor(scene, 0)

          for {other, _} <- Map.delete(c.side.leads, lead),
              do: refute(Cinematic.get_actor(scene, Scene.lead(other)))

          assert Enum.any?(scene.texts, &match?({_at, ^text}, &1))
          assert length(scene.cameras) == 9

          # The effect that mutes the game's audio mutes the lead's music as well.
          effects = for %{visual_effect_id: id} <- Cinematic.packets(scene, viewer), do: id
          assert 24_222 in effects
          refute 21_853 in effects
        end
      end
    end
  end

  test "each player sees the singers of their own quest alone, where both quests' stand", %{
    zone: zone
  } do
    # Those of a side who share a place with the other's. (A Sticky Singer is in view at her own step alone.)
    shared = fn side, step ->
      [webbed, devoured, sticky] = Enum.map(side.caught, &elem(&1, 1))
      if step == 2, do: [sticky], else: [webbed, devoured, elem(side.desynced, 0), side.dead]
    end

    for {side, other} <- Enum.zip(@sides, Enum.reverse(@sides)), step <- [0, 2] do
      id = 95_000 + 10 * System.unique_integer([:positive])
      on_exit(fn -> MemoryStore.reset(id) end)
      own = shared.(side, step)
      c = at_step(%{id: id, zone: zone, side: side}, step, hd(own))
      hidden = hidden(c)
      for creature <- own, do: refute(unit(c, creature).entity.guid in hidden)

      # The honey round the Sticky Singer lies there for either quest, before her step as well.
      honey =
        for u <- Instance.creatures_in_range(zone, @sticky_marker, 25.0, false),
            u.entity.creature_id == 64_947,
            do: u.entity.guid

      assert length(honey) == 7
      assert Enum.all?(honey, &(&1 not in hidden))
      for creature <- shared.(other, step), do: assert(unit(c, creature).entity.guid in hidden)
      Instance.leave(zone, c.guid)
    end
  end

  # -- helpers -------------------------------------------------------------------------------------

  # The player with the steps before `step` done, beside `creature`.
  defp at_step(c, step, creature) do
    MemoryStore.reset(c.id)

    MemoryStore.save_quest(c.id, %{
      id: c.side.quest,
      state: 1,
      flags: 2,
      objectives: for(i <- 0..5, do: if(i < step, do: 1, else: 0)),
      checklist: %{},
      reset: nil
    })

    come(c, creature)
  end

  defp come(c, creature) do
    at = unit(c, creature).entity.position

    client = connection()

    guid =
      enter(c.zone, client,
        id: c.id,
        position: at,
        character: [level: 50, faction_id: c.side.faction, race: c.side.race],
        health: 5_000_000
      )

    Map.merge(c, %{guid: guid, at: at, client: client})
  end

  # The unit stays in the player's view, though its use is spent (`{:keep_used, ...}`).
  defp assert_stays(c, unit) do
    refute_receive {:sent, :server_entity_destroy, <<^unit::little-32, _::binary>>, _}, 1_000
    assert c.client in CreatureViewers.viewers(unit)
    assert unit in hidden(c)
  end

  defp hidden(c), do: c.zone |> Instance.hidden_units(c.guid) |> MapSet.to_list()

  # The player chooses the lead and hands the quest in, without leaving the zone.
  defp handed_in(c, lead) do
    c = ready(c, lead)
    hand_in(c)
    assert eventually(fn -> state(c) == 3 end, @patience)
    %{c | at: unit(c, c.side.giver).entity.position}
  end

  # The lead is chosen, and the quest not handed in yet.
  defp ready(c, lead) do
    c = at_step(c, 5, lead)
    Instance.entity_interact(c.zone, c.guid, unit(c, lead).entity.guid)
    assert eventually(fn -> state(c) == 2 end, @patience)
    c
  end

  defp hand_in(c), do: Instance.quest_complete(c.zone, c.guid, c.side.quest, 0, false)

  # One more player on the same quest.
  defp player(c, n) do
    id = c.id + n
    on_exit(fn -> MemoryStore.reset(id) end)
    %{c | id: id}
  end

  # The quest's music on the player, and what the script did about it.
  defp music(c) do
    for %{spell4_id: spell} <- Instance.spell_state(c.zone, c.guid).auras,
        spell in @music,
        do: spell
  end

  defp music_actions(%{zone: zone, guid: player}) do
    for {_script, {kind, ^player, spell}} when kind in [:apply_aura, :remove_aura] <-
          actions(zone),
        do: {kind, spell}
  end

  # Since the scene `module` began.
  defp music_changes(c, module) do
    player = c.guid

    since =
      c.zone
      |> actions()
      |> Enum.reverse()
      |> Enum.take_while(fn {_script, action} -> action != {:cinematic, player, module} end)
      |> Enum.reverse()

    for {_script, {kind, ^player, spell}} when kind in [:apply_aura, :remove_aura] <- since,
        do: {kind, spell}
  end

  defp end_scene(c), do: Instance.cinematic_state(c.zone, c.guid, @cinematic_ended)

  defp band(c), do: Enum.sort(for u <- near(c, c.side.chorus), do: u.entity.guid)

  # Where the script sent the singer whom the player freed at `step`.
  defp runs(c, step) do
    player = c.guid

    for {_script, {:move_to, {:spawned, {:freed, {^player, _quest, ^step}}}, to, _speed}} <-
          actions(c.zone),
        do: to
  end

  defp use_unit(c, creature),
    do: Instance.activate_unit(c.zone, c.guid, unit(c, creature).entity.guid)

  # One more use of the unit, whether it counts or not. (A press without a cast is over once the zone has taken it: the next
  # look at the zone comes after it.)
  defp press(c, creature) do
    player = c.guid
    unit = unit(c, creature).entity.guid
    Instance.activate_unit(c.zone, player, unit, :plain)
    assert_action(c.zone, {:keep_used, ^player, ^unit})
  end

  defp unit(c, creature) do
    assert [unit] = creatures_of(c.zone, creature, {4200.0, -940.0, -4500.0}, 1_500.0)
    unit
  end

  defp near(c, creature), do: creatures_of(c.zone, creature, c.at, 60.0)

  # The units spawned for the test's own player: the tests share the zone.
  defp mine(c, creature),
    do:
      c.zone
      |> creatures_of(creature, c.at, 200.0)
      |> Enum.filter(&(&1.spawn_def[:only_for] == c.guid))

  defp quest(c), do: Enum.find(MemoryStore.load(c.id), &(&1.id == c.side.quest))
  defp state(c), do: quest(c).state
  defp objectives(c), do: quest(c).objectives

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
