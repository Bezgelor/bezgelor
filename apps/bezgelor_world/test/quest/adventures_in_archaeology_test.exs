defmodule BezgelorWorld.Quest.AdventuresInArchaeologyTest do
  @moduledoc """
  "Adventures in Archaeology" (9182, Dominion, and 9176, Exile; The Defile, #1469): "Escort Professor Stephanus to his first stop", the second, the
  third, and back to his research area. Walking up to the first and the third place did their steps, with neither the
  professor nor anybody to fight. A recording of the released game shows him follow the player, cloaked, work at the
  stops and be attacked at two of them (`BezgelorData.QuestCompanions`, `BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestCompanions, QuestHoldouts, Store, Terrain}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.QuestCompanions, as: Script

  @patience 20_000
  @far {3700.0, -960.0, -4500.0}

  @scientist 2

  # The quest, its people and its places, per faction.
  @dominion %{
    quest: 9182,
    faction: 166,
    race: 5,
    before: 9683,
    giver: 54_686,
    companion: 54_688,
    steps: [16_622, 18_274, 18_275, 18_277],
    consoles: [62_678, 62_679, 63_441],
    attackers: [58_289, nil, 57_049],
    approach: [623_253, 623_274],
    begun: [623_258, nil, 623_286],
    cry: 635_735,
    attacker_says: [541_288, nil, 611_427],
    done: [623_260, 623_278, 623_289]
  }

  # The Exiles' quest of the same name, mirrored: no recording of it was found.
  @exile %{
    quest: 9176,
    faction: 167,
    race: 1,
    before: nil,
    giver: 54_689,
    companion: 54_690,
    steps: [16_595, 18_184, 18_186, 18_187],
    consoles: [60_276, 60_277, 63_403],
    attackers: [58_289, nil, 56_309],
    approach: [623_039, 623_046],
    begun: [623_041, nil, 623_078],
    cry: 635_643,
    attacker_says: [541_288, nil, 531_812],
    done: [623_042, 623_047, 623_119]
  }

  for side <- [@dominion, @exile] do
    @side side
    describe "quest #{side.quest}" do
      setup do
        {:ok, Map.put(zone(@side), :side, @side)}
      end

      for {step, progress} <- [{0, [0, 0, 0, 0]}, {1, [1, 0, 0, 0]}, {2, [1, 1, 0, 0]}] do
        test "coming to the place of step #{step} does not do it", ctx do
          guid = come(ctx, unquote(progress), @far)
          Instance.player_moved(ctx.zone, guid, place(ctx.side, unquote(step)), nil)
          Process.sleep(2_500)
          assert objectives(ctx) == unquote(progress)
        end
      end

      test "who takes the quest is joined where the giver stands, and followed", ctx do
        [giver | _] = creatures_of(ctx.zone, ctx.side.giver, place(ctx.side, 0), 400.0)
        guid = come(ctx, nil, giver.entity.position)
        assert {:ok, _} = Instance.quest_command(ctx.zone, guid, {:add, ctx.side.quest})
        assert unit = companion(ctx)
        assert distance(unit.entity.position, giver.entity.position) < 3.0
        assert eventually(fn -> cloaked?(ctx) end, @patience), "it cloaks at the giver"

        {x, y, z} = giver.entity.position
        to = {x + 25.0, y, z}
        Instance.player_moved(ctx.zone, guid, to, nil)
        assert eventually(fn -> distance(companion(ctx).entity.position, to) < 6.0 end, @patience)
      end

      test "the first stop: it speaks, goes to work, is attacked when the console is used, and follows again",
           ctx do
        guid = come(ctx, [0, 0, 0, 0], @far)

        refute eventually(fn -> units(ctx) != [] end, 1_500),
               "it is not there #{Script.reach()} m away"

        Instance.player_moved(ctx.zone, guid, place(ctx.side, 0), nil)
        assert said?(ctx, Enum.at(ctx.side.approach, 0))
        assert heard?(Enum.at(ctx.side.approach, 0)), "the player is sent the line"
        assert marked(ctx) == [{guid, place(ctx.side, 0)}]
        {_, spot, _} = go(ctx.side, 0)

        assert eventually(
                 fn -> distance(companion(ctx).entity.position, spot) < 1.0 end,
                 @patience
               )

        refute cloaked?(ctx), "it shows itself to work"

        at = use_console(ctx, guid, 0)
        win(ctx, guid, 0)
        assert eventually(fn -> objectives(ctx) == [1, 0, 0, 0] end, @patience)
        assert said?(ctx, Enum.at(ctx.side.done, 0))

        assert eventually(
                 fn -> distance(companion(ctx).entity.position, at) < 6.0 end,
                 @patience
               )

        assert cloaked?(ctx)
        assert marked(ctx) == [{guid, place(ctx.side, 1)}]
      end

      test "the second stop is done by its console", ctx do
        guid = come(ctx, [1, 0, 0, 0], place(ctx.side, 1))
        assert said?(ctx, Enum.at(ctx.side.approach, 1))
        assert objectives(ctx) == [1, 0, 0, 0]
        use_console(ctx, guid, 1)
        assert eventually(fn -> objectives(ctx) == [1, 1, 0, 0] end, @patience)
        assert said?(ctx, Enum.at(ctx.side.done, 1))
      end

      test "the crystals: the assassin comes when they are used, and his death does the step",
           ctx do
        guid = come(ctx, [1, 1, 0, 0], place(ctx.side, 2))
        assert companion(ctx)
        assert eventually(fn -> cloaked?(ctx) end, @patience)
        use_console(ctx, guid, 2)
        # The zone keeps only its last 100 actions. Check what came before the cry
        # while it is still in the log, then read the spawn and reply together.
        attacker = Enum.at(ctx.side.attackers, 2)
        arrives? = &match?({"PathHoldout", {:spawn, ^attacker, _, _}}, &1)
        log = log_when_said(ctx, ctx.side.cry)
        before_cry = Enum.take_while(log, &(not says?(&1, ctx.side.cry)))
        refute Enum.any?(before_cry, arrives?)

        assert eventually(fn -> not cloaked?(ctx) end, @patience), "its cloak fails"
        log = win(ctx, guid, 2)
        assert comes = Enum.find_index(log, arrives?)
        assert line = Enum.find_index(log, &says?(&1, Enum.at(ctx.side.attacker_says, 2)))
        assert comes < line

        assert eventually(fn -> objectives(ctx) == [1, 1, 1, 0] end, @patience)
        assert said?(ctx, Enum.at(ctx.side.done, 2))
        assert cloaked?(ctx)
      end

      test "at the camp the quest is achieved and the companion goes", ctx do
        guid = come(ctx, [1, 1, 1, 0], place(ctx.side, 2))
        assert companion(ctx)
        Instance.player_moved(ctx.zone, guid, place(ctx.side, 3), nil)
        assert eventually(fn -> objectives(ctx) == [1, 1, 1, 1] end, @patience)
        assert eventually(fn -> units(ctx) == [] end, @patience)
      end

      test "abandoning the quest sends it away", ctx do
        guid = come(ctx, [1, 0, 0, 0], place(ctx.side, 0))
        assert companion(ctx)
        Instance.quest_abandon(ctx.zone, guid, ctx.side.quest)
        assert eventually(fn -> units(ctx) == [] end, @patience)
      end

      test "each of two players has a companion of their own, seen by nobody else", ctx do
        guid = come(ctx, [1, 0, 0, 0], place(ctx.side, 0))
        other = come(%{ctx | id: ctx.id + 1}, [1, 0, 0, 0], place(ctx.side, 0))
        assert eventually(fn -> length(units(ctx)) == 2 end, @patience)
        assert MapSet.new(units(ctx), & &1.spawn_def[:only_for]) == MapSet.new([guid, other])
      end

      test "a player who walks off while it works is called back, and followed when far", ctx do
        guid = come(ctx, [0, 0, 0, 0], place(ctx.side, 0))
        {_, spot, _} = go(ctx.side, 0)

        assert eventually(
                 fn ->
                   units(ctx) != [] and distance(companion(ctx).entity.position, spot) < 1.0
                 end,
                 @patience
               )

        {x, y, z} = place(ctx.side, 0)
        Instance.player_moved(ctx.zone, guid, {x - 50.0, y, z}, nil)

        assert said?(
                 ctx,
                 for(%{on: :away, act: {:say, text, _}} <- stop(ctx.side, 0).does, do: text)
                 |> hd()
               )

        far = {x - 70.0, y, z}
        Instance.player_moved(ctx.zone, guid, far, nil)

        assert eventually(
                 fn -> distance(companion(ctx).entity.position, far) < 6.0 end,
                 @patience
               )
      end

      test "the lines are the client's, and the units its rows", ctx do
        c = record(ctx.side)
        assert Enum.map(c.stops, & &1.objective_id) == ctx.side.steps
        {:ok, info} = Info.get(ctx.side.quest)
        assert Enum.map(info.objectives, & &1.id) == ctx.side.steps

        for id <- [c.creature_id, c.giver, c.marker],
            do: assert({:ok, _} = Store.get_creature_full(id))

        for step <- c.joined ++ Enum.flat_map(c.stops, & &1.does),
            {:say, text, _} <- [step.act] do
          assert {:ok, line} = BezgelorData.get_text(text)
          assert is_binary(line) and line != ""
        end

        assert c.provenance in ["reference", "derived", "guess"] and c.basis != ""
      end
    end
  end

  # What does not hang on the faction.
  describe "the companion" do
    setup do
      {:ok, Map.put(zone(@dominion), :side, @dominion)}
    end

    for {how, away} <- [{"dies", :die}, {"leaves the zone", :leave}, {"is far away", :far}] do
      test "goes when its player #{how}, with the marker", ctx do
        guid = come(ctx, [1, 0, 0, 0], place(ctx.side, 1))
        assert companion(ctx)

        case unquote(away) do
          :die ->
            BezgelorWorld.GodMode.set(guid, false)
            assert {:ok, :killed} = Instance.death_admin(ctx.zone, guid, :kill)

          :leave ->
            Instance.remove_entity(ctx.zone, guid)

          :far ->
            Instance.player_moved(ctx.zone, guid, @far, nil)
        end

        assert eventually(fn -> units(ctx) == [] and marked(ctx) == [] end, @patience)
      end
    end

    test "cannot be fought", ctx do
      guid = come(ctx, [1, 1, 0, 0], place(ctx.side, 2))
      %{entity: %{guid: unit, health: health}} = companion(ctx)
      damage(ctx.zone, unit, guid, 100_000_000)
      Process.sleep(500)
      assert [%{entity: %{guid: ^unit, health: ^health}}] = units(ctx)
    end

    test "says a Scientist's line to a Scientist", ctx do
      guid = come(ctx, [1, 0, 0, 0], place(ctx.side, 1), active_path: @scientist)
      assert said?(ctx, Enum.at(ctx.side.approach, 1))
      use_console(ctx, guid, 1)
      assert said?(ctx, 623_275)
      refute 623_278 in said(ctx)
    end

    test "cloaks and follows again when the time is up", ctx do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.05)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
      guid = come(ctx, [1, 1, 0, 0], place(ctx.side, 2))
      assert eventually(fn -> cloaked?(ctx) end, @patience)
      use_console(ctx, guid, 2)
      assert eventually(fn -> not cloaked?(ctx) end, @patience)
      assert eventually(fn -> cloaked?(ctx) end, @patience)
      assert objectives(ctx) == [1, 1, 0, 0]
    end

    test "cloaks and follows again when its player is let go from the fight", ctx do
      guid = come(ctx, [1, 1, 0, 0], place(ctx.side, 2))
      # (another stays in it, so that it goes on)
      other = come(%{ctx | id: ctx.id + 1}, [1, 1, 0, 0], place(ctx.side, 2))
      assert eventually(fn -> cloaked?(ctx, guid) and cloaked?(ctx, other) end, @patience)
      use_console(ctx, guid, 2)

      assert eventually(fn -> not cloaked?(ctx, guid) and not cloaked?(ctx, other) end, @patience)

      {x, y, z} = place(ctx.side, 2)

      # (in two steps: farther than 60 m from it, it would be placed anew, cloaked)
      for away <- [50.0, 95.0] do
        to = {x - away, y, z}
        Instance.player_moved(ctx.zone, guid, to, nil)

        assert eventually(
                 fn -> distance(companion(ctx, guid).entity.position, to) < 6.0 end,
                 @patience
               )
      end

      assert eventually(fn -> cloaked?(ctx, guid) end, @patience)
      refute cloaked?(ctx, other)
    end

    test "cries for help for a player who comes into the fight", ctx do
      guid = come(ctx, [1, 1, 0, 0], place(ctx.side, 2))
      {x, y, z} = place(ctx.side, 2)
      other = come(%{ctx | id: ctx.id + 1}, [1, 1, 0, 0], {x - 100.0, y, z})
      assert eventually(fn -> cloaked?(ctx, guid) and cloaked?(ctx, other) end, @patience)
      use_console(ctx, guid, 2)
      assert eventually(fn -> not cloaked?(ctx, guid) end, @patience)
      assert cloaked?(ctx, other)
      Instance.player_moved(ctx.zone, other, {x - 10.0, y, z}, nil)
      # (its cry first: placed anew beside its player, it is without its cloak for a moment)
      assert eventually(fn -> ctx.side.cry in said_by(ctx, other) end, @patience)
      assert eventually(fn -> not cloaked?(ctx, other) end, @patience)
    end

    test "does nothing more of a fight that is lost", ctx do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.005)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
      guid = come(ctx, [1, 1, 0, 0], place(ctx.side, 2))
      assert eventually(fn -> cloaked?(ctx) end, @patience)
      use_console(ctx, guid, 2)

      after_cry = fn ->
        ctx.zone |> actions() |> Enum.drop_while(&(not says?(&1, ctx.side.cry)))
      end

      cloak = record(ctx.side).cloak
      cloaks? = &match?({_, {:apply_aura, _, ^cloak}}, &1)

      assert eventually(fn -> after_cry.() != [] end, @patience)
      # (the last of `begun` would come 5.75 s after its start)
      Process.sleep(6_000)
      assert [_ | rest] = Enum.drop_while(after_cry.(), &(not cloaks?.(&1)))
      refute Enum.any?(rest, &says?(&1, Enum.at(ctx.side.begun, 2)))
      refute Enum.any?(rest, &match?({_, {:remove_aura, _, ^cloak, _}}, &1))
      assert cloaked?(ctx)
    end

    test "does not ask a player who comes near in the fight to use the console", ctx do
      {x, y, z} = place(ctx.side, 0)
      guid = come(ctx, [0, 0, 0, 0], place(ctx.side, 0))
      other = come(%{ctx | id: ctx.id + 1}, [0, 0, 0, 0], {x - 50.0, y, z})
      assert companion(ctx, guid) && companion(ctx, other)
      use_console(ctx, guid, 0)
      line = Enum.at(ctx.side.begun, 0)

      assert eventually(
               fn -> line in said_by(ctx, guid) and line in said_by(ctx, other) end,
               @patience
             )

      Instance.player_moved(ctx.zone, other, {x - 10.0, y, z}, nil)
      # (it goes to its work, 2.25 s after the line would have come)
      assert eventually(fn -> not cloaked?(ctx, other) end, @patience)
      refute Enum.at(ctx.side.approach, 0) in said_by(ctx, other)
    end

    test "stands upright at its work", ctx do
      come(ctx, [1, 0, 0, 0], place(ctx.side, 1))
      {_, {x, _, z}, {lx, _, lz}} = go(ctx.side, 1)
      yaw = :math.atan2(-(lx - x), -(lz - z))

      assert eventually(
               fn ->
                 match?([_ | _], units(ctx)) and
                   abs(elem(companion(ctx).entity.rotation, 0) - yaw) < 0.05
               end,
               @patience
             )

      assert_in_delta elem(companion(ctx).entity.rotation, 1), 0.0, 0.01
    end
  end

  test "the attackers come as the recording shows, and as event 597 says" do
    for {step, first, delay} <- [
          {16_622, 100, 0},
          {18_275, 100, 2_500},
          {16_595, 100, 0},
          {18_186, 3_000, 0}
        ] do
      holdout = QuestHoldouts.get(step)
      assert holdout.initial_spawn_time == first, "#{step}"
      assert [%{delay_ms: ^delay}] = holdout.waves
    end
  end

  @tag :terrain
  test "a companion works on the ground" do
    for c <- QuestCompanions.all(),
        stop <- c.stops,
        %{act: {:go, {x, y, z}, _}} <- stop.does,
        ground = Terrain.height_at(c.world, x, z),
        do: assert_in_delta(y, ground, 1.0, "#{c.name}: #{stop.objective_id}")
  end

  test "a stop whose place does its step belongs to the script, and no other does" do
    for c <- QuestCompanions.all(), stop <- c.stops do
      owned = Registry.owned_objective?(stop.objective_id)
      assert owned == (stop.reach_m != nil), "#{c.name}: #{stop.objective_id}"
    end
  end

  test "every world with a companion runs the script" do
    for world <- QuestCompanions.all() |> Enum.map(& &1.world) |> Enum.uniq(),
        do:
          assert(
            Enum.any?(Registry.lookup(:map, world), &match?({Script, _}, &1)),
            "world #{world}"
          )
  end

  # -- helpers ------------------------------------------------------------------------------------

  defp zone(_side) do
    id = 91_000 + 10 * System.unique_integer([:positive])
    for i <- [id, id + 1], do: MemoryStore.reset(i)
    on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)
    scripts = for {module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 880_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    %{id: id, zone: zone}
  end

  # A player at `position` with the quest at `progress` (nil: not taken yet).
  defp come(ctx, progress, position, character \\ []) do
    if progress, do: save(ctx, progress)

    if ctx.side.before,
      do:
        MemoryStore.save_quest(ctx.id, %{
          id: ctx.side.before,
          state: 3,
          flags: 0,
          objectives: [],
          reset: nil
        })

    guid =
      enter(ctx.zone, connection(),
        id: ctx.id,
        position: position,
        character: [level: 50, faction_id: ctx.side.faction, race: ctx.side.race] ++ character
      )

    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp save(ctx, progress),
    do:
      MemoryStore.save_quest(ctx.id, %{
        id: ctx.side.quest,
        state: 1,
        flags: 2,
        objectives: progress,
        checklist: %{},
        reset: nil
      })

  defp objectives(ctx) do
    with %{objectives: objectives} <-
           Enum.find(MemoryStore.load(ctx.id), &(&1.id == ctx.side.quest)),
         do: objectives
  end

  defp record(side), do: Enum.find(QuestCompanions.all(), &(&1.quest_id == side.quest))
  defp stop(side, i), do: Enum.at(record(side).stops, i)
  defp place(side, i), do: stop(side, i).position

  defp go(side, i),
    do: Enum.find_value(stop(side, i).does, &(match?({:go, _, _}, &1.act) && &1.act))

  defp units(ctx), do: creatures_of(ctx.zone, ctx.side.companion, place(ctx.side, 0), 600.0)

  defp companion(ctx) do
    eventually(fn -> List.first(units(ctx)) end, @patience)
  end

  # The one of player `guid`.
  defp companion(ctx, guid) do
    eventually(fn -> Enum.find(units(ctx), &(&1.spawn_def[:only_for] == guid)) end, @patience)
  end

  defp cloaked?(ctx), do: Enum.any?(units(ctx), &under?(&1, record(ctx.side).cloak))
  defp cloaked?(ctx, guid), do: ctx |> companion(guid) |> under?(record(ctx.side).cloak)

  defp under?(unit, spell),
    do: Enum.any?(Map.get(unit, :auras, %{}), fn {_, aura} -> aura.spell4_id == spell end)

  # The markers that lie there: whose, and where.
  defp marked(ctx) do
    for unit <- creatures_of(ctx.zone, record(ctx.side).marker, place(ctx.side, 0), 600.0),
        unit.spawn_def[:only_for] != nil,
        do: {unit.spawn_def[:only_for], unit.entity.position}
  end

  defp use_console(ctx, guid, i) do
    [console | _] =
      creatures_of(ctx.zone, Enum.at(ctx.side.consoles, i), place(ctx.side, i), 40.0)

    Instance.player_moved(ctx.zone, guid, console.entity.position, nil)
    Instance.activate_unit(ctx.zone, guid, console.entity.guid)
    console.entity.position
  end

  defp win(ctx, guid, i) do
    attacker = Enum.at(ctx.side.attackers, i)
    assert QuestHoldouts.holdout?(Enum.at(ctx.side.steps, i))

    find = fn ->
      ctx.zone
      |> creatures_of(attacker, place(ctx.side, i), 60.0)
      |> Enum.find(&(&1.entity.health > 0))
    end

    assert unit = eventually(find, @patience)
    assert said?(ctx, Enum.at(ctx.side.begun, i))
    log = log_when_said(ctx, Enum.at(ctx.side.attacker_says, i))
    damage(ctx.zone, unit.entity.guid, guid, 100_000_000)
    log
  end

  defp said?(ctx, text_id), do: is_list(log_when_said(ctx, text_id))

  defp log_when_said(ctx, text_id) do
    read = fn ->
      log = actions(ctx.zone)
      if Enum.any?(log, &says?(&1, text_id)), do: log
    end

    eventually(read, @patience) ||
      flunk("#{text_id} is not said: #{inspect(did(ctx), limit: :infinity)}")
  end

  defp said(ctx), do: for({_, {:say, _, {_, text}}} <- actions(ctx.zone), do: text)

  # What the companion of player `guid` said.
  defp said_by(ctx, guid) do
    tag = {:companion, {guid, ctx.side.quest}}
    for {_, {:say, {:spawned, ^tag}, {_, text}}} <- actions(ctx.zone), do: text
  end

  defp says?({_, {:say, _, {_, text}}}, text), do: true
  defp says?(_action, _text), do: false

  # Is the player sent the line (ServerChat: channel, chat id, three flags, realm, sender, its name and realm, presence,
  # text)?
  defp heard?(text_id) do
    {:ok, line} = BezgelorData.get_text(text_id)

    r = PacketReader.new(await_packet(:server_chat, @patience))
    {:ok, _, r} = PacketReader.read_bits(r, 14 + 64 + 3 + 14 + 64)
    {:ok, _, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text == line or heard?(text_id)
  end

  defp did(ctx) do
    done = Enum.reject(actions(ctx.zone), &match?({_, {:move_to, _, _, _}}, &1))
    {done, script_state(ctx.zone, "QuestCompanions"), script_errors(ctx.zone)}
  end

  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
