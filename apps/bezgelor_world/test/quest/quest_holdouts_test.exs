defmodule BezgelorWorld.Quest.QuestHoldoutsTest do
  @moduledoc """
  Quest steps that are a holdout (`BezgelorData.QuestHoldouts`, `BezgelorWorld.Scripts.QuestHoldouts`): "Defend the
  Gate" (4954, Galeras, #1294) and "Ravenous Dusk" (6900, Celestion, #1332). Their CompleteEvent step was read as
  naming a public event the server does not run, so its marker did it and no enemy came. Recordings show a holdout:
  three waves, the holdout window, and the step done when the last wave is dead. "Gallow's Departed" (4023, Algoroc,
  #1513) adds attackers who run in from points of their own, a wave that comes a while after it is announced, and
  what the mourners say. "Last One In, Shut the Door" (4853, Algoroc, #929) has two, each started at its console and
  fought there, far from the step's marker. "The Lifeblood Pool" (6956, Celestion, #1565) starts by talking to somebody,
  who walks to the root and works there while it is fought, and runs off afterwards. "Terminated!" (5696, Deradune,
  #1479) has no marker: it is fought at the console that starts it, and each wave comes whole from one of ten points.
  "Artemis Pinned" (6271, Wilderrun, #1441) has a rival run up at the victory, and its last attacker shouts as she comes
  and dies; "Walking into a Trap" (6227) is its counterpart. "Sanctuary Enshrined" (6618, Celestion, #1561) has three
  whose steps are the use of a stone: the use did the step, and no enemy came. "In Too Deep" (8127,
  Southern Grimvault, #3022) ends with somebody who runs to where the quest is handed in, which does its last step.
  "Rescuing the Chief Mineralogist" (7426, Malgrave, #1150) starts with the unit it saves, who then runs to safety: the
  quest's last step.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorData.Paths, as: PathData
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerPathSoldierHoldOutNextWave}
  alias BezgelorWorld.{CreatureViewers, DesignedSpawns}
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureCombat, PlayerQuests, VisibilityGates}

  @gate 4954
  @gate_step 7260
  @dusk 6900
  @dusk_step 12_928
  # "Striking Morale": the Crimson Legion Battle Flag that starts it, and its attackers (TargetGroup 3760)
  @morale 4805
  @morale_step 7733
  @morale_flag 21_829
  @conscript 21_811
  @ensign 21_810
  @cavalier 22_235
  @heavy_ensign 22_236
  # its red standards and the blue ones that take their places: the four swapped first, two of each, then the flag
  @standards [{17_866, 17_867}, {21_759, 21_790}, {21_760, 21_791}, {21_825, 21_827}]
  @blue_flag 21_952
  # "Rowsdower at Stake": the monster's step (`rowsdower_at_stake_test.exs` plays it)
  @stake_step 12_763
  @charge 32_826
  @memorial 4023
  @memorial_step 5281

  # "Gruesome Secrets" (5630): `BezgelorWorld.Quest.GruesomeSecretsTest`
  @secrets 5630
  @secrets_step 8314

  @soldier 19_174
  @cadet 19_694
  @ghoul 33_741
  @wight 33_742
  @malignant 33_743
  @carver 17_974
  @pounder 17_975
  @breaker 17_976
  @gunner 17_977
  # Chronicler Holt, who speaks at the memorial, and the mourners
  @holt 17_748
  @citizens [17_750, 17_751, 17_752, 17_753, 17_754]
  @exo_lab 4853
  # {step, its console, event, the door's force field its attackers come from}
  @first_console {6_751, 18_341, 97, {4930.5, -4283.4}}
  @second_console {6_852, 18_342, 98, {4923.1, -4167.7}}
  @scientist 23_993
  @probe 22_290
  @augmentor 22_293
  # "The Justice Assembly" (test/quest/the_justice_assembly_test.exs)
  @assembly_step 6634
  # "Darkspur Karaoke" (test/quest/darkspur_karaoke_test.exs)
  @karaoke_step 13_274
  @pool 6956
  @pool_step 12_725
  # "Blademother's Refuge" (6371), whose own tests are in blademothers_refuge_test.exs
  @refuge_step 14_704
  # "Seeking the Source", the quest before it: who is on 6956 has done it (prerequisite 22484 shows Polovic to them)
  @before_pool 6955
  @guardian 33_230
  @demetra 33_061
  # "Dark Moodie Magic" (test/quest/dark_moodie_magic_test.exs)
  @skeleton_step 16_341
  @saving 7426
  @saving_step 13_676
  @mineralogist 35_880
  # {wave, its attackers}, as the recording's name plates have them
  @sandthorne [
    {0, %{36_005 => 1, 36_006 => 1, 36_007 => 1}},
    {1, %{35_943 => 1, 36_007 => 1}},
    {2, %{35_944 => 1, 36_006 => 1}},
    {3, %{35_946 => 1, 35_947 => 2}},
    {4, %{35_942 => 1, 35_947 => 1}}
  ]
  # Attackers whose own row does not name the quest, and what ties them to it ("Treacherous Territory": "... - D1 Holdout -
  # Ellevar Tract 1.2", the first two with no quest, the third with 6593)
  @described_elsewhere %{
    {6956, 33_061} => "Quest2 6956 completed summary, text 309835",
    {6271, 27_527} => "the only Creature2 row named Torine Fastpaw, the attackers' name in the recording",
    {6227, 27_527} => "the same",
    {5696, 24_232} => "Creature2 24232, Q5695 Holdout: the quest before it, which has no holdout",
    {6589, 30_534} => "the holdout of Ellevar Tract 1.2, as 30248's row, and the recording",
    {6589, 30_535} => "the holdout of Ellevar Tract 1.2, as 30248's row, and the recording",
    {6589, 30_533} => "the holdout of Ellevar Tract 1.2, as 30248's row, and the recording",
    {5501, 23_775} => "TargetGroup 7690, \"Q5501 - Ancient Skeletons\"",
    {5501, 23_790} => "TargetGroup 7690, \"Q5501 - Ancient Skeletons\"",
    # ("[Holdout] ... - Grimvault" names no quest; the recording has the three names in its waves)
    {8127, 38_295} => "[Holdout] Rancid Peep - Holdout Fodder - Grimvault",
    {8127, 38_297} => "[Holdout] Sandrot Slitherer - Holdout Fodder - Grimvault",
    {8127, 46_576} => "Eyeblight Corruptor - Grimvault",
    # (a guess: the Exile twin's)
    {7670, 38_295} => "[Holdout] Rancid Peep - Holdout Fodder - Grimvault",
    {7670, 38_297} => "[Holdout] Sandrot Slitherer - Holdout Fodder - Grimvault",
    {7670, 46_576} => "Eyeblight Corruptor - Grimvault",
    # ("Palehusk ... - Holdout" names no quest; the crates beside them, 36403, name both quests)
    {7443, 36_399} => "Palehusk Raider - Holdout",
    {7443, 36_400} => "Palehusk Junker - Holdout",
    {7443, 36_401} => "Palehusk Scavenger - Holdout",
    {7443, 36_402} => "Palehusk Meatfiend - Holdout",
    {7442, 36_399} => "Palehusk Raider - Holdout",
    {7442, 36_400} => "Palehusk Junker - Holdout",
    {7442, 36_401} => "Palehusk Scavenger - Holdout",
    {7442, 36_402} => "Palehusk Meatfiend - Holdout"
  }
  # (the Sandthorne of the camp round the Mineralogist, whose rows name the zone's other quests)
  @described_by_name_plates for {_, wave} <- @sandthorne,
                                {creature, _} <- wave,
                                do: {7426, creature}
  # Polovic's lines in the chat (her first two, as the first wave comes, as each wave falls, as the last one falls)
  @polovic_lines [480_633, 328_881, 328_864, 492_041, 492_041, 492_041, 492_042]
  # Alchemist Polovic, and the copy of her that leaves when the step is done
  @polovic 33_231
  @polovic_copy 36_253
  # "Terminated!": the Eldan Power Controller that starts it, the Eldan Fail-Safe after it, the Hillscourge Pest
  @terminated 5696
  @terminated_step 8494
  @controller 24_931
  @fail_safe 24_934
  @pest 24_232

  @territory 6589
  @territory_step 10_251
  # The poisoned spirit-walker who starts it, the copy of him that takes the quest in, and the High Priest who looks on
  @walker 30_248
  @walker_after 30_561
  @high_priest 30_220
  @hydroguard 30_533
  @mist_dancer 30_534
  @wave_caller 30_535
  @trial 6340
  @trial_step 9747
  @sword 47_853
  @aspirant 28_301
  @petitioner 40_266
  # Varonia Cazalon's hologram
  @varonia 48_936
  @holotable 48_939
  # "Yatish's Ultimatum" (test/quest/yatishs_ultimatum_test.exs)
  @banner_step 13_592
  @pinned 6271
  @pinned_step 9574
  # The Torine who attack in Wilderrun: Fastpaws (a row that names no quest), and a Sister at the end (the row of 6271)
  @fastpaw 27_527
  @pinned_sister 29_863
  @artemis 27_988
  @artemis_cambots [59_253, 59_254]
  @artemis_datachron 47_595
  @rival_dorian 29_580
  # "Walking into a Trap", the Exiles' counterpart
  @trap 6227
  @trap_step 9498
  @trap_sister 27_919
  @dorian 27_843
  @dorian_datachron 47_594
  @rival_artemis 29_575
  @sanctuary 6618
  # {step, its stone, event, Kaiya's lines (at the start, as each wave comes, after the victory), index in the quest}
  @stones [
    {10_289, 30_622, 290, [270_320, 439_980, 439_978, 270_507], 1},
    {10_309, 30_623, 291, [270_320, 439_954, 439_964, 270_507], 2},
    {10_310, 30_624, 292, [270_320, 439_995, 439_993, 270_506], 3}
  ]
  # Tender Kaiya at a stone, and her spells: "Q6618 - Binding", "Level Up and Leave", "Leave"
  @kaiya 31_224
  @binding 34_313
  @level_up_and_leave 35_262
  @leave 35_263
  @invader 30_641
  @huntress 30_642
  @helmstriker 30_643
  @too_deep 8127
  @pod_step 14_700
  # Its Dominion twin, with Tinia Pates in the pod
  @dominion_deep 7670
  @dominion_pod_step 14_409
  @dominion_pod 39_350
  @tinia 39_361
  # The Locked Cryo Pod, and Samantha Dustland, who is in it
  @pod 40_945
  @samantha 40_919
  @peep 38_295
  @slitherer 38_297
  @corruptor 46_576
  # "Soldier Holdout Ring - Global Soldier Holdout Unit"
  @ring 16_585

  # Kit Brinny, 33 m from the holdout's marker (WorldLocation2 14672), where the recording's player fights.
  @kit {4629.0, -847.7, -2366.7}
  @at_charge {3846.0, -837.5, -2455.0}
  @far_away {4300.0, -847.0, -2300.0}

  @success 9
  @fail_time 1
  @fail_death 6
  @fail_leave 5

  # How long a test waits for what has to come (ms). Only one that fails waits that long: a busy machine is slow.
  @patience 30_000

  describe "the data" do
    test "each record is a quest's step whose event, its data or the record's, is a holdout with that many waves" do
      # (a quest that is not here has a test file of its own)
      for step <- [
            @memorial_step,
            elem(@first_console, 0),
            elem(@second_console, 0),
            @gate_step,
            @pool_step,
            @morale_step,
            @territory_step,
            @stake_step,
            @secrets_step,
            @trap_step,
            @pinned_step,
            @trial_step,
            @banner_step,
            @terminated_step,
            @dusk_step,
            @karaoke_step,
            @skeleton_step,
            @dominion_pod_step,
            @pod_step,
            @refuge_step,
            @saving_step
            | for({step, _, _, _, _} <- @stones, do: step)
          ],
          do: assert(QuestHoldouts.holdout?(step))

      for h <- QuestHoldouts.all() do
        {:ok, info} = Info.get(h.quest_id)
        step = Enum.find(info.objectives, &(&1.id == h.objective_id))
        event = h.event

        case Enum.find(@stones, &(elem(&1, 0) == h.objective_id)) do
          # ("Defend Judge Kain" has no data, its record names the event)
          nil when h.objective_id == @assembly_step -> assert %{type: 5, data: 0} = step
          nil -> assert %{type: 25, data: ^event} = step
          {_, stone, ^event, _, _} -> assert %{type: 12, data: ^stone} = step
        end

        waves =
          for w <- Store.list(:path_soldier_event_waves), w.pathSoldierEventId == event, do: w

        # (event 92 has each of its three waves three times over: the client counts an index once)
        # ("Primal Extraction": two rows for each event, and three waves in the recording of all three)
        rows = waves |> Enum.map(& &1.waveIndex) |> Enum.uniq() |> length()
        assert length(h.waves) == if(h.quest_id == 6995, do: 3, else: rows), h.name

        assert h.provenance in ["reference", "derived", "guess"] and h.basis != ""
      end
    end

    test "the attackers are creatures described with the quest's number, named in its basis, or named for the quest elsewhere" do
      for h <- QuestHoldouts.all(), %{spawns: spawns} <- h.waves, {creature, count} <- spawns do
        {:ok, row} = Store.get_creature_full(creature)

        # (a creature, not a prop: the Thumper's Lopp Hookah, "Q7145 Flavor", is CreationTypeEnum 10)
        assert row[:CreationTypeEnum] == 0, "#{h.name}: #{creature} is no creature"

        # (a row that does not name the quest: the record's basis names the row and says why it is that one)
        assert row.description =~ ~r/Q#{h.quest_id}\b/ or h.basis =~ ~r/\b#{creature}\b/ or
                 Map.has_key?(@described_elsewhere, {h.quest_id, creature}) or
                 {h.quest_id, creature} in @described_by_name_plates,
               "#{h.name}: #{creature}"

        assert count > 0
      end
    end

    test "no attacker is the unit its record starts with, its ring, or one who takes a pose, walks or leaves in it" do
      for h <- QuestHoldouts.all() do
        # (who gets up where an attacker fell is that attacker: Master Rodaeus of Gruesome Secrets)
        leavers = Enum.reject(h.leavers, &(&1.on == :won and &1.body == &1.creature_id))

        others =
          [QuestHoldouts.starter(h), h.ring] ++
            Enum.map(h.poses ++ h.walks ++ leavers, & &1.creature_id)

        for %{spawns: spawns} <- h.waves,
            {creature, _} <- spawns,
            do: assert(creature not in others, "#{h.name}: #{creature}")
      end
    end

    test "a body somebody gets up from is one of the record's attackers" do
      for h <- QuestHoldouts.all(), %{body: body} when body != nil <- h.leavers do
        assert body in for(%{spawns: spawns} <- h.waves, {creature, _} <- spawns, do: creature),
               "#{h.name}: #{body}"
      end
    end

    test "the times and the place are the client's" do
      assert %{
               initial_spawn_time: 8_500,
               max_time_between_waves: 30_000,
               max_event_time: 180_000,
               type: 0
             } =
               gate = QuestHoldouts.get(@gate_step)

      assert gate.world == 51
      assert distance(gate.position, {4659.67, -855.47, -2377.45}) < 0.1

      assert %{initial_spawn_time: 3_000, max_time_between_waves: 35_000, max_event_time: 180_000} =
               QuestHoldouts.get(@dusk_step)

      assert %{
               initial_spawn_time: 1_500,
               max_time_between_waves: 40_000,
               max_event_time: 90_000,
               type: 2
             } =
               QuestHoldouts.get(@morale_step)

      assert %{
               initial_spawn_time: 4_000,
               max_time_between_waves: 20_000,
               max_event_time: 120_000,
               type: 2,
               at_marker?: false,
               world: 22
             } =
               QuestHoldouts.get(@terminated_step)
    end

    test "the unit a holdout is started with stands in its world: captured, or placed by the generator" do
      for %{start: {how, starter}} = h <- QuestHoldouts.all(), how in [:use, :talk] do
        captured =
          case Store.get_creature_spawns(h.world) do
            {:ok, zone} ->
              Enum.any?(
                Map.get(zone, :creature_spawns, []) ++ Map.get(zone, :object_spawns, []),
                &(&1.creature_id == starter)
              )

            :error ->
              false
          end

        assert captured or
                 Enum.any?(DesignedSpawns.for_world(h.world), &(&1.creature_id == starter)),
               "#{h.name}: #{starter} stands nowhere in world #{h.world}"
      end
    end

    # The spell takes its caster away; `leave_ms` is for one that does not, and a despawn can wait 100 ms for a Finish.
    test "who leaves with a spell is not taken away before the spell does it" do
      spells =
        for h <- QuestHoldouts.all(), l <- h.leavers, spell <- [l.casts.won, l.casts.lost], spell != nil, do: {l.leave_ms, spell}

      assert length(spells) == 6

      for {leave_ms, spell} <- spells do
        assert [%{effectType: 0x61, delayTime: delay}] = Store.get_spell4_effects(spell)
        assert leave_ms > delay + 100
      end
    end

    test "every world with a holdout runs the script" do
      for world <- QuestHoldouts.all() |> Enum.map(& &1.world) |> Enum.uniq() do
        assert Enum.any?(
                 Registry.lookup(:map, world),
                 &match?({BezgelorWorld.Scripts.QuestHoldouts, _}, &1)
               ),
               "world #{world}"
      end
    end
  end

  describe "what does the step" do
    test "not its marker, and not the public event that has the same number" do
      for h <- QuestHoldouts.all() do
        {:ok, info} = Info.get(h.quest_id)
        step = Enum.find_index(info.objectives, &(&1.id == h.objective_id))
        objective = Enum.at(info.objectives, step)
        refute ObjectiveRules.event_stand_in?(objective), h.name
        refute ObjectiveRules.location_objective?(objective), h.name

        # (the steps its victory does as well are open until then)
        progress =
          for {o, i} <- Enum.with_index(info.objectives),
              do: if(i < step and o.id not in h.also_does, do: Info.max_progress(o), else: 0)

        quest = %{id: h.quest_id, state: 1, flags: 0, objectives: progress, reset: nil}
        log = %QuestLog{quests: %{h.quest_id => quest}}
        refute QuestLog.waiting_for_event?(log, h.event), h.name

        # (the public event of that number does not do the step either, where the server runs one: 422 is a step of the
        # Hycrest Insurrection)
        {after_event, _} =
          PlayerQuests.objective(%{quests: log, character: %{id: 1}}, 25, h.event)

        assert after_event.quests.quests[h.quest_id].objectives == progress, h.name
      end
    end
  end

  describe "Defend the Gate" do
    setup :zone

    test "accepting it starts three waves of four; the last one's death does the step", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      conn = connection()
      guid = hardy(zone, conn, id: id, position: @kit, character: [level: 14], health: 5_000_000)
      accept(zone, guid, @gate)
      stop_clock(zone, 3_000)

      # The window opens at once: initial delay, no wave yet (wave index -1: the client shows the whole 3:00).
      assert %{event: 85, mode: 2, wave: 0xFFFFFFFF} =
               status(await_packet(:server_path_soldier_holdout_status, @patience))

      for wave <- 0..2 do
        assert next_wave() == {85, wave}
        units = wave_units(zone, [@soldier, @cadet], 4)

        assert Enum.frequencies_by(units, & &1.entity.creature_id) == %{
                 @soldier => 2,
                 @cadet => 2
               }

        assert Enum.all?(
                 units,
                 &(distance(&1.entity.position, QuestHoldouts.get(@gate_step).position) < 45.0)
               )

        assert objectives(id, @gate) == [0], "wave #{wave}"
        kill(zone, units, guid)
      end

      assert ending() == {85, @success}

      assert eventually(fn -> objectives(id, @gate) == [1] end, @patience),
             inspect(objectives(id, @gate))

      assert script_errors(zone) == []
    end

    test "the next wave comes 10 s after a wave is dead, before the clock's 30 s", %{
      id: id,
      zone: zone
    } do
      scale_time(0.5)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      stop_clock(zone, 10_000)

      # Killed as soon as the zone has it: the pause is the plan's only while the clock's next wave is
      # further off than that.
      kill(zone, wave_units(zone, [@soldier, @cadet], 4), guid)
      assert next_wave() == {85, 0}

      # (5 s here; the clock's 15 s are held, so nothing else brings it, and the kill has 10 s before the clock's
      # next wave would shorten the pause)
      assert_action(zone, {:timer, :wave, 5_000}, @patience)
      assert next_wave() == {85, 1}
    end

    # Each event shows its own words in the window, the last one staying: "Holdout starting!" for a status,
    # "Incoming!" for a wave, which the recording shows at every wave.
    test "a wave is announced after the status that goes with it", %{id: id, zone: zone} do
      scale_time(0.1)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      _ = await_packet(:server_path_soldier_holdout_status, @patience)

      # Nobody kills the first wave, so the second comes by the clock.
      order =
        for _ <- 1..4 do
          assert_receive {:sent, opcode, _, _}
                         when opcode in [
                                :server_path_soldier_holdout_status,
                                :server_path_soldier_hold_out_next_wave
                              ],
                         @patience

          opcode
        end

      assert order == [
               :server_path_soldier_holdout_status,
               :server_path_soldier_hold_out_next_wave,
               :server_path_soldier_holdout_status,
               :server_path_soldier_hold_out_next_wave
             ]
    end

    test "standing at the marker without the quest, or with it done, starts nothing", %{
      id: id,
      zone: zone
    } do
      save(id, @gate, 2, [1])
      marker = QuestHoldouts.get(@gate_step).position
      enter(zone, connection(), id: id, position: marker, character: [level: 14])
      enter(zone, connection(), id: id + 1, position: marker, character: [level: 14])
      Process.sleep(3_500)
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert script(zone, "PathHoldout") == nil
    end

    test "a player who is still arriving at the place starts it when the arrival is over", %{
      id: id,
      zone: zone
    } do
      Application.put_env(:bezgelor_world, :arrival_grace_ms, 5_000)
      on_exit(fn -> Application.put_env(:bezgelor_world, :arrival_grace_ms, 0) end)
      save(id, @gate, 1, [0])
      before = System.monotonic_time(:millisecond)

      hardy(zone, connection(),
        id: id,
        position: QuestHoldouts.get(@gate_step).position,
        character: [level: 14, arriving: true],
        health: 5_000_000
      )

      _ = await_packet(:server_path_soldier_holdout_status, @patience)
      assert System.monotonic_time(:millisecond) - before >= 5_000
    end

    test "everybody dead ends it; a player who comes back to the place alive starts it again", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      marker = QuestHoldouts.get(@gate_step).position
      save(id, @gate, 1, [0])

      guid =
        hardy(zone, connection(),
          id: id,
          position: marker,
          character: [level: 14],
          health: 5_000_000
        )

      stop_clock(zone, 3_000)
      assert next_wave() == {85, 0}

      _ = wave_units(zone, [@soldier, @cadet], 4)
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {85, @fail_death}

      assert eventually(fn -> alive(zone, [@soldier, @cadet], marker) == [] end, @patience),
             "the wave left the field"

      assert objectives(id, @gate) == [0]
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      assert next_wave() == {85, 0}
    end

    test "the attackers follow a player who backs away inside the holdout", %{id: id, zone: zone} do
      scale_time(0.2)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      stop_clock(zone, 3_000)
      assert next_wave() == {85, 0}
      first = MapSet.new(wave_units(zone, [@soldier, @cadet], 4), & &1.entity.guid)
      Process.sleep(4_000)

      # From Kit (33 m from the marker) straight back to 47 m, past the default leash of 40 m.
      {mx, my, mz} = QuestHoldouts.get(@gate_step).position
      {kx, _, kz} = @kit

      for step <- 1..15 do
        part = 1 + step * 0.03
        Instance.player_moved(zone, guid, {mx + (kx - mx) * part, my, mz + (kz - mz) * part}, nil)
        Process.sleep(250)
      end

      Process.sleep(2_000)

      now = System.monotonic_time(:millisecond)

      wave =
        for id <- [@soldier, @cadet],
            c <- creatures_of(zone, id, {mx, my, mz}, 120.0),
            c.entity.guid in first,
            do: {c.ai.state, distance(CreatureCombat.current_position(c, now), {mx, my, mz})}

      # (at Kit they fight at 28 m from the marker)
      assert length(wave) == 4

      assert Enum.all?(wave, fn {state, from_marker} ->
               state == :combat and from_marker > 36.0
             end),
             inspect(wave)
    end

    test "leaving the place ends it for the player", %{id: id, zone: zone} do
      scale_time(0.2)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      _ = await_packet(:server_path_soldier_holdout_status, @patience)
      Instance.player_moved(zone, guid, @far_away, nil)
      assert ending() == {85, @fail_leave}
      assert objectives(id, @gate) == [0]
    end

    test "a script reload ends the run and leaves nothing of it behind", %{
      id: id,
      zone: {world, instance} = zone
    } do
      scale_time(0.2)
      marker = QuestHoldouts.get(@dusk_step).position
      save(id, @dusk, 1, [1, 0, 0])

      hardy(zone, connection(),
        id: id,
        position: marker,
        character: [level: 14],
        health: 5_000_000
      )

      assert next_wave() == {334, 0}
      # (a wave runs; how many of it are there by now depends on the machine)
      assert eventually(fn -> alive(zone, [@ghoul], marker) != [] end, @patience)
      assert [%{spawn_def: %{entity_type: 10}}] = creatures_of(zone, @ring, marker, 1.0)

      send(GenServer.whereis(Instance.via_tuple(world, instance)), :scripts_reloaded)
      assert ending() == {334, 8}

      assert eventually(
               fn ->
                 creatures_of(zone, @ring, marker, 10.0) == [] and
                   alive(zone, [@ghoul], marker) == []
               end,
               @patience
             )

      assert next_wave() == {334, 0}
    end

    test "a second player on the step joins the running holdout and shares it", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)

      first =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, first, @gate)
      # (not the check every 2 s, which takes the second in)
      stop_clock(zone, 3_000)
      assert next_wave() == {85, 0}

      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      save(other, @gate, 1, [0])
      marker = QuestHoldouts.get(@gate_step).position
      test = self()
      relay = spawn_link(fn -> relay(test) end)

      hardy(zone, connection(relay),
        id: other,
        position: marker,
        character: [level: 14],
        health: 5_000_000
      )

      assert_receive {:other, {:sent, :server_path_soldier_holdout_status, _, _}}, @patience

      for _ <- 0..2 do
        kill(zone, wave_units(zone, [@soldier, @cadet], 4), first)
      end

      assert eventually(
               fn -> objectives(id, @gate) == [1] and objectives(other, @gate) == [1] end,
               @patience
             )
    end
  end

  describe "a quest's run" do
    setup :zone

    test "nobody kills the wave: the time runs out and the step stays open", %{id: id, zone: zone} do
      scale_time(0.02)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      assert ending() == {85, @fail_time}
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      assert objectives(id, @gate) == [0]
    end

    test "the waves come in at the marker and the Defender's line goes out; after a win the bodies stay",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      marker = QuestHoldouts.get(@gate_step).position

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      stop_clock(zone, 3_000)
      assert [_defender] = creatures_of(zone, 19_819, marker, 10.0)

      assert eventually(
               fn ->
                 match?(
                   [%{spawn_def: %{entity_type: 10}}],
                   creatures_of(zone, @ring, marker, 1.0)
                 )
               end,
               @patience
             ),
             "the ring lies at the marker while the holdout runs"

      assert_action(zone, {:say, {:creature_id, 19_819}, {:text_id, 171_106}}, @patience)

      for _ <- 0..2 do
        units = wave_units(zone, [@soldier, @cadet], 4)
        assert Enum.all?(units, &(distance(&1.spawn_position, marker) < 3.5))
        kill(zone, units, guid)
      end

      assert ending() == {85, @success}
      assert eventually(fn -> creatures_of(zone, @ring, marker, 10.0) == [] end, @patience)

      assert Enum.sum(
               for c <- [@soldier, @cadet], do: length(creatures_of(zone, c, marker, 70.0))
             ) >= 4

      assert alive(zone, [@soldier, @cadet], marker) == []
    end

    # They went for the nearest player of the whole zone, on the quest or not.
    test "the attackers come for who takes part, not for somebody nearer to where they come in",
         %{
           id: id,
           zone: zone
         } do
      marker = QuestHoldouts.get(@gate_step).position
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)

      hardy(zone, connection(),
        id: other,
        position: marker,
        character: [level: 14],
        health: 5_000_000
      )

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      assert next_wave() == {85, 0}
      assert targets(wave_units(zone, [@soldier, @cadet], 4)) == [guid]
    end

    test "attackers whose player died come for another who takes part", %{id: id, zone: zone} do
      scale_time(0.5)
      {guid, second} = two_on_the_step(zone, id)
      assert next_wave() == {85, 0}
      assert targets(wave_units(zone, [@soldier, @cadet], 4)) == [second]
      assert {:ok, :killed} = Instance.death_admin(zone, second, :kill)

      # (the next wave's attackers would send these too)
      stop_clock(zone, 3_000)
      marker = QuestHoldouts.get(@gate_step).position

      assert eventually(
               fn -> targets(alive(zone, [@soldier, @cadet], marker)) == [guid] end,
               @patience
             )
    end

    # Two connections report independently. Check who received each reason, in either order.
    for {how, words} <- [zone: "leaves the zone", place: "goes too far away"] do
      test "a dead player does not hold it alone: it is lost when the last one alive #{words}", %{
        id: id,
        zone: zone
      } do
        scale_time(0.2)
        connections = {ending_connection(:leaver), ending_connection(:dead)}
        {guid, second} = two_on_the_step(zone, id, connections)
        stop_clock(zone, 3_000)
        assert next_wave() == {85, 0}
        assert {:ok, :killed} = Instance.death_admin(zone, second, :kill)

        case unquote(how) do
          :zone -> Instance.leave(zone, guid)
          :place -> Instance.player_moved(zone, guid, @far_away, nil)
        end

        endings =
          for _ <- 1..2 do
            {who, data} = await_packet(:server_path_soldier_holdout_end, @patience)
            {who, decode_ending(data)}
          end

        assert Enum.sort(endings) == [dead: {85, @fail_death}, leaver: {85, @fail_leave}]
      end
    end

    test "a stealthed player is passed over for one the attackers can see", %{id: id, zone: zone} do
      {guid, second} = two_on_the_step(zone, id)

      Instance.cast_spell(zone, second, %{
        spell4_id: 46_073,
        target_id: second,
        user_initiated: false
      })

      _ = await_packet(:server_unit_stealth, @patience)
      assert next_wave() == {85, 0}
      assert targets(wave_units(zone, [@soldier, @cadet], 4)) == [guid]
    end

    # The zone's own aggro starts no fight with a player under an AggroImmune aura (GitHub #1989);
    # the attackers are not sent at one either, and are once it has ended.
    test "a player no creature may start a fight with is sent the attackers once that ends", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      # "Q4508 - Aggro Immune - Cinematic": one AggroImmune row of 10 s.
      Instance.cast_spell(zone, guid, %{spell4_id: 28_899, target_id: guid, user_initiated: false})

      assert eventually(fn -> aggro_immune?(zone, guid) end, @patience)
      accept(zone, guid, @gate)
      stop_clock(zone, 3_000)
      _ = wave_units(zone, [@soldier, @cadet], 4)

      # From one look at the zone, as soon as it has the wave (and not after the packets the client's parser checks):
      # the attackers' targets while the aura still lasts.
      assert {true, [nil]} = immune_and_targets(zone, guid),
             "the aura ended before the wave was counted, or an attacker was sent at the player"

      assert next_wave() == {85, 0}

      marker = QuestHoldouts.get(@gate_step).position

      assert eventually(
               fn -> targets(alive(zone, [@soldier, @cadet], marker)) == [guid] end,
               @patience
             )
    end

    test "a player who drops the quest is out of it", %{id: id, zone: zone} do
      scale_time(0.2)

      guid =
        hardy(zone, connection(),
          id: id,
          position: @kit,
          character: [level: 14],
          health: 5_000_000
        )

      accept(zone, guid, @gate)
      assert next_wave() == {85, 0}
      Instance.quest_abandon(zone, guid, @gate)
      assert ending() == {85, @fail_leave}
    end

    test "with nobody alive at the place a lost one does not start again", %{id: id, zone: zone} do
      scale_time(0.05)
      marker = QuestHoldouts.get(@gate_step).position
      save(id, @gate, 1, [0])

      guid =
        hardy(zone, connection(),
          id: id,
          position: marker,
          character: [level: 14],
          health: 5_000_000
        )

      stop_clock(zone)
      assert next_wave() == {85, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {85, @fail_death}
      Process.sleep(3_000)
      assert script(zone, "PathHoldout") == nil
    end

    test "a player on the step starts it within 20 m of the place", %{id: id, zone: zone} do
      scale_time(0.05)
      save(id, @gate, 1, [0])
      {x, y, z} = QuestHoldouts.get(@gate_step).position

      guid =
        hardy(zone, connection(),
          id: id,
          position: {x + 22.0, y, z},
          character: [level: 14],
          health: 5_000_000
        )

      Process.sleep(3_000)
      assert script(zone, "PathHoldout") == nil
      Instance.player_moved(zone, guid, {x + 18.0, y, z}, nil)
      assert next_wave() == {85, 0}
    end

    test "a lost Ravenous Dusk starts again without using the charge again", %{id: id, zone: zone} do
      scale_time(0.2)
      save(id, @dusk, 1, [1, 0, 0])
      place = QuestHoldouts.get(@dusk_step).position

      guid =
        hardy(zone, connection(),
          id: id,
          position: place,
          character: [level: 14],
          health: 5_000_000
        )

      assert next_wave() == {334, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {334, @fail_death}
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      assert next_wave() == {334, 0}
    end
  end

  describe "Striking Morale" do
    setup :zone

    # The recording (Kirsti, part 39, from 20:51). Its marker, at the flag, did the step for who came to it
    # (report 2335).
    test "coming to the flag does nothing; using it starts a holdout of 90 s, whose waves come again until it is won",
         %{id: id, zone: zone} do
      scale_time(0.2)
      {x, y, z} = flag_place()
      guid = at_the_flag(zone, id, {x + 15.0, y, z})
      Instance.player_moved(zone, guid, flag_place(), nil)
      Process.sleep(2_500)
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert Enum.at(objectives(id, @morale), 5) == 0

      [flag] = creatures_of(zone, @morale_flag, flag_place(), 5.0)
      [blue] = creatures_of(zone, @blue_flag, flag.spawn_position, 0.1)
      assert blue.entity.guid in Instance.hidden_units(zone, guid)
      Instance.activate_unit(zone, guid, flag.entity.guid)
      stop_clock(zone, 3_000)
      assert %{event: 107} = status(await_packet(:server_path_soldier_holdout_status, @patience))

      first = %{@conscript => 1, @ensign => 1}
      second = %{@conscript => 1, @cavalier => 1}
      third = %{@conscript => 1, @cavalier => 1, @heavy_ensign => 1}

      for {wave, expected} <- [
            {0, first},
            {1, second},
            {2, third},
            {3, third},
            {0, first},
            {1, second}
          ] do
        assert next_wave() == {107, wave}
        units = morale_units(zone, expected |> Map.values() |> Enum.sum())
        assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected

        # (nor does the use do the flag's own optional step: the recording's tracker shows it until the victory)
        assert Enum.drop(objectives(id, @morale), 4) == [0, 0]
        refute flag.entity.guid in Instance.hidden_units(zone, guid)
        kill(zone, units, guid)
      end

      # (won when its time is up, 18 s here, with a wave still alive: the clock is stopped, so its end is sent by hand)
      assert next_wave() == {107, 2}
      assert Holdout.max_time_ms(QuestHoldouts.get(@morale_step)) == 18_000
      trigger(zone, "PathHoldout", :on_timer, [:time_up, nil])
      assert ending() == {107, @success}
      assert eventually(fn -> Enum.drop(objectives(id, @morale), 4) == [1, 1] end, @patience)

      # (the blue standard takes the red flag's place as the quest is achieved, Creature2 21952's gate 7122 and 21829's
      # 12610; in the recording at 22:28.5)
      assert eventually(
               fn ->
                 hidden = Instance.hidden_units(zone, guid)
                 flag.entity.guid in hidden and blue.entity.guid not in hidden
               end,
               @patience
             )

      assert script_errors(zone) == []
    end

    test "a wave comes 2 s after the last of the one before dies, and the rows run again; a Soldier's do not" do
      h = QuestHoldouts.get(@morale_step)
      assert Holdout.timed?(h) and Holdout.repeats?(h)
      assert Holdout.clear_pause_ms(h) == 2_000
      assert for(n <- 0..6, do: Holdout.row(h, n)) == [0, 1, 2, 3, 0, 1, 2]
      assert for(n <- 1..6, do: Holdout.wave_number(h, n)) == [0, 1, 2, 3, 0, 1]

      soldier = PathData.holdout(34)
      assert Holdout.timed?(soldier)
      refute Holdout.repeats?(soldier)
      assert Holdout.row(soldier, 5) == 5
    end

    # (once the rows have all come, a wave nobody kills still brings the next one at the event's 40 s, and a clear
    # still brings the next one at once)
    test "after its last row a wave left alive brings the next one in 40 s, and a clear at once",
         %{id: id, zone: zone} do
      scale_time(0.2)
      guid = at_the_flag(zone, id, flag_place())
      [flag] = creatures_of(zone, @morale_flag, flag_place(), 5.0)
      Instance.activate_unit(zone, guid, flag.entity.guid)
      stop_clock(zone, 3_000)

      # (each release arms the event's 40 s, 8 s at this scale; a clear in between arms the pause)
      for {wave, count} <- [{0, 2}, {1, 2}, {2, 3}, {3, 3}] do
        assert next_wave() == {107, wave}
        assert eventually(fn -> last_wave_timer(zone) == 8_000 end, @patience)
        kill(zone, morale_units(zone, count), guid)
      end

      assert next_wave() == {107, 0}
      assert %{next_wave_at: due, wave_at: released} = script_state(zone, "PathHoldout")
      assert due - released == 8_000
      # (the release after the last row arms it too)
      assert eventually(fn -> last_wave_timer(zone) == 8_000 end, @patience)
      # (the clock is stopped, so the wave it brings is sent by hand)
      trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
      assert next_wave() == {107, 1}
      assert eventually(fn -> last_wave_timer(zone) == 8_000 end, @patience)

      kill(zone, morale_units(zone, 4), guid)
      assert next_wave() == {107, 2}
      assert eventually(fn -> last_wave_timer(zone) == 8_000 end, @patience)
    end

    # (WorldLocation2 16028, 16029, 16030: next to the marker 16027 in the table, and named by no other)
    test "its attackers come in from the three points west of the flag", %{id: id, zone: zone} do
      scale_time(0.2)
      guid = at_the_flag(zone, id, flag_place())
      [flag] = creatures_of(zone, @morale_flag, flag_place(), 5.0)
      Instance.activate_unit(zone, guid, flag.entity.guid)
      stop_clock(zone, 3_000)
      assert next_wave() == {107, 0}
      kill(zone, morale_units(zone, 2), guid)
      assert next_wave() == {107, 1}
      kill(zone, morale_units(zone, 2), guid)
      assert next_wave() == {107, 2}

      points =
        for id <- [16_028, 16_029, 16_030] do
          {:ok, row} = Store.get_world_location(id)
          {row.position0, row.position2}
        end

      spawned = for unit <- morale_units(zone, 3), do: unit.spawn_position

      for {px, pz} <- points,
          do:
            assert(
              Enum.any?(spawned, fn {x, _, z} -> abs(x - px) < 0.1 and abs(z - pz) < 0.1 end),
              inspect(spawned)
            )
    end

    # (Creature2 17867, 21790, 21791 and 21827: their gates 7103, 7104, 7105 and 7113 ask for the unit's own bit in its
    # step, or for the step done)
    test "a blue standard stands where a red one was, for who has swapped that one", %{
      id: id,
      zone: zone
    } do
      pairs = standards(zone)
      assert length(pairs) == 8
      save(id, @morale, 1, [0, 0, 0, 0, 0, 0])
      [{first, _} | _] = pairs

      # (four levels above the Dominion Bucklers who stand there, so that none of them takes the player on during a
      # swap: a knockback would stop its cast)
      guid =
        hardy(zone, connection(),
          id: id,
          position: first.spawn_position,
          character: [level: 22],
          health: 5_000_000
        )

      Enum.reduce(pairs, pairs, fn {red, blue}, [_ | left] ->
        assert_shown(zone, guid, red: [{red, blue} | left])
        Instance.player_moved(zone, guid, red.spawn_position, nil)
        Instance.activate_unit(zone, guid, red.entity.guid)
        assert_shown(zone, guid, red: left, blue: pairs -- left)
        left
      end)

      assert Enum.take(objectives(id, @morale), 4) == [2, 2, 2, 2]
    end

    test "who has handed it in sees the blue standards, and who has not taken it the red ones",
         %{id: id, zone: zone} do
      pairs = standards(zone)
      [{first, _} | _] = pairs

      new =
        enter(zone, connection(), id: id, position: first.spawn_position, character: [level: 18])

      assert_shown(zone, new, red: pairs)

      MemoryStore.reset(id + 1)
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      save(id + 1, @morale, 3, [])

      done =
        enter(zone, connection(),
          id: id + 1,
          position: first.spawn_position,
          character: [level: 18]
        )

      assert_shown(zone, done, blue: pairs)
    end

    test "the dead lie on the way up to Trooper Rowe once it is achieved, and stay", %{
      id: id,
      zone: zone
    } do
      rowe = {5293.5, -820.4, -3503.5}

      dead =
        for kind <- [21_937, 21_938, 21_939], c <- creatures_of(zone, kind, rowe, 45.0), do: c

      assert dead |> Enum.map(& &1.entity.creature_id) |> Enum.frequencies() == %{
               21_937 => 2,
               21_938 => 1,
               21_939 => 4
             }

      # (the two on the ramp are tilted with it, which the client does only for a unit in the Free mode)
      ramp = for c <- dead, elem(c.spawn_position, 2) > -3471, do: c
      assert length(ramp) == 2

      for c <- ramp do
        create = ServerEntityCreate.from_creature(c)
        {_yaw, pitch, roll} = create.rotation
        assert {create.mode, pitch < -0.3, roll > 0.2} == {3, true, true}
      end

      # {the state of 4805, of 4806 "Confront Colonel Audax", whether they are in view} (the client's gate 7124 also asks
      # that 4806 is not achieved or not completed, one of the two: that is always so)
      for {{morale, audax, seen?}, i} <-
            Enum.with_index([{1, nil, false}, {2, nil, true}, {3, nil, true}, {3, 3, true}]) do
        who = id + i
        MemoryStore.reset(who)
        on_exit(fn -> MemoryStore.reset(who) end)
        {:ok, info} = Info.get(@morale)

        save(
          who,
          @morale,
          morale,
          if(morale == 3,
            do: [],
            else: Enum.map(info.objectives, &if(morale == 2, do: Info.max_progress(&1), else: 0))
          )
        )

        if audax, do: save(who, 4806, audax, [1])
        guid = enter(zone, connection(), id: who, position: rowe, character: [level: 18])

        assert eventually(
                 fn ->
                   hidden = Instance.hidden_units(zone, guid)
                   Enum.all?(dead, &(&1.entity.guid in hidden != seen?))
                 end,
                 @patience
               ),
               "4805 #{morale}, 4806 #{inspect(audax)}"
      end
    end

    # (`/c quest step`, or a save from before the bits were kept)
    test "a step done without its standards shows the blue ones alone", %{id: id, zone: zone} do
      pairs = standards(zone)
      guid = at_the_flag(zone, id, elem(hd(pairs), 0).spawn_position)
      assert_shown(zone, guid, blue: pairs)
    end

    # (`/c quest step 4805 5` does the flag's own step too, and the client offers the flag only while that is open)
    test "a quest put at its last step starts it for who stands at the flag", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      at_the_flag(zone, id, flag_place(), 1)
      check(zone)
      assert script(zone, "PathHoldout")
      stop_clock(zone, 3_000)
      assert next_wave() == {107, 0}
    end

    test "the day-one bot uses the flag itself: no step counts that" do
      h = QuestHoldouts.get(@morale_step)
      assert BezgelorWorld.DayOne.Knowledge.holdout_start(h) == {:unit, @morale_flag}
    end

    test "a lost one starts again when the flag is used again", %{id: id, zone: zone} do
      scale_time(0.2)
      guid = at_the_flag(zone, id, flag_place())
      [flag] = creatures_of(zone, @morale_flag, flag_place(), 5.0)
      Instance.activate_unit(zone, guid, flag.entity.guid)
      stop_clock(zone, 3_000)
      assert next_wave() == {107, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {107, @fail_death}
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      # (standing there is not enough, once the rest after the last one, 2 s here, is over)
      Process.sleep(2_300)
      check(zone)
      refute script(zone, "PathHoldout")
      refute flag.entity.guid in Instance.hidden_units(zone, guid)
      Instance.activate_unit(zone, guid, flag.entity.guid)
      assert next_wave() == {107, 0}
    end
  end

  describe "Terminated!" do
    setup context, do: zone(context, 22)

    # Its clock's next wave is 24 s after the start, not 30: at a fifth of the time that left 1.8 s to hold the timers of
    # 3 s, here it is 5.4 s. From 0.375 on the 8 s after a cleared wave would be held too.
    @broodlab_share 0.35

    # The recording (PrimevalWolf, part 26, from 23:25): the controller did the fight's step with its own before.
    test "using the controller does its own step only and starts a holdout of 120 s of four Pests again and again",
         %{id: id, zone: zone} do
      scale_time(@broodlab_share)
      guid = in_broodlab(zone, id)
      controller = console(zone, @controller)
      Instance.activate_unit(zone, guid, controller.entity.guid)
      stop_clock(zone, 3_000)
      assert %{event: 172} = status(await_packet(:server_path_soldier_holdout_status, @patience))
      assert eventually(fn -> objectives(id, @terminated) == [1, 0, 0] end, @patience)

      # (the event has one wave: its number is sent each time)
      for _ <- 1..4 do
        assert next_wave() == {172, 0}
        kill(zone, pests(zone), guid)
        assert objectives(id, @terminated) == [1, 0, 0]
      end

      assert Holdout.max_time_ms(QuestHoldouts.get(@terminated_step)) == 42_000
      trigger(zone, "PathHoldout", :on_timer, [:time_up, nil])
      assert ending() == {172, @success}
      assert eventually(fn -> objectives(id, @terminated) == [1, 1, 0] end, @patience)
      assert script_errors(zone) == []
    end

    # A cast on a unit of `PlayerQuests.kept_when_used?/1` is refused while the unit is spent for the player ("Extra Crispy" 5531);
    # the controller has done its own step by then, and still starts the fight that is not won.
    test "a lost one starts again when the controller, which stays in view, is cast on again", %{id: id, zone: zone} do
      scale_time(@broodlab_share)
      guid = in_broodlab(zone, id)
      controller = console(zone, @controller).entity.guid
      Instance.activate_unit(zone, guid, controller, :cast, 1)
      stop_clock(zone, 3_000)
      assert next_wave() == {172, 0}
      assert eventually(fn -> objectives(id, @terminated) == [1, 0, 0] end, @patience)
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {172, @fail_death}
      # (only the use can start it then, not the look for a player at the place)
      hold_check(zone)
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      Instance.activate_unit(zone, guid, controller, :cast, 2)
      assert next_wave() == {172, 0}
      assert script_errors(zone) == []
    end

    test "each wave comes whole from one of the ten points, drawn as it comes" do
      h = QuestHoldouts.get(@terminated_step)
      assert Holdout.timed?(h) and Holdout.repeats?(h)
      assert Holdout.clear_pause_ms(h) == 8_000

      # (WorldLocation2 18480 to 18484 and 18498 to 18502, which no table names)
      points =
        for id <- Enum.concat(18_480..18_484, 18_498..18_502) do
          {:ok, row} = Store.get_world_location(id)
          assert row.worldId == h.world
          {row.position0, row.position1, row.position2}
        end

      assert [%{one_of: from, spawns: [{@pest, 4}]}] = h.waves
      assert length(from) == 10
      for {a, b} <- Enum.zip(from, points), do: assert(distance(a, b) < 0.2)

      drawn = for _ <- 1..500, uniq: true, do: Holdout.entrance(h, 0, h.position)
      assert Enum.sort(drawn) == Enum.sort(from)

      # (a wave without such points comes in at the place)
      gate = QuestHoldouts.get(@gate_step)
      assert Holdout.entrance(gate, 0, gate.position) == gate.position
    end

    test "a wave's four Pests come in together, at the point's height", %{id: id, zone: zone} do
      scale_time(@broodlab_share)
      guid = in_broodlab(zone, id)
      Instance.activate_unit(zone, guid, console(zone, @controller).entity.guid)
      stop_clock(zone, 3_000)
      [%{one_of: points}] = QuestHoldouts.get(@terminated_step).waves

      for _ <- 1..3 do
        assert next_wave() == {172, 0}
        units = pests(zone)
        radius = Holdout.spawn_radius() + 0.5

        # (the points' heights differ from the place's by 0.8 m at most)
        assert Enum.any?(points, fn {_, y, _} = point ->
                 Enum.all?(units, fn %{spawn_position: {_, unit_y, _} = at} ->
                   distance(at, point) < radius and abs(unit_y - y) < 0.1
                 end)
               end),
               inspect(for u <- units, do: u.spawn_position)

        # (80 m and the way from the place to the farthest of the ten points, 18499)
        for u <- units, do: assert_in_delta(Map.get(u, :leash_range, 0.0), 143.97, 0.1)

        kill(zone, units, guid)
      end
    end

    test "both consoles stay in view once used", %{id: id, zone: zone} do
      save(id, @terminated, 1, [0, 1, 0])
      place = QuestHoldouts.get(@terminated_step).position

      guid =
        hardy(zone, connection(),
          id: id,
          position: place,
          character: [level: 9, faction_id: 166],
          health: 5_000_000
        )

      # (let into the holdout of another player, who has yet to use the controller)
      controller = console(zone, @controller)
      Instance.activate_unit(zone, guid, controller.entity.guid)
      assert eventually(fn -> objectives(id, @terminated) == [1, 1, 0] end, @patience)

      fail_safe = console(zone, @fail_safe)
      Instance.player_moved(zone, guid, fail_safe.entity.position, nil)
      Instance.activate_unit(zone, guid, fail_safe.entity.guid)
      assert eventually(fn -> objectives(id, @terminated) == [1, 1, 1] end, @patience)
      refute fail_safe.entity.guid in Instance.hidden_units(zone, guid)
      refute controller.entity.guid in Instance.hidden_units(zone, guid)
    end

    test "the controller stays in view while and after its holdout is fought", %{
      id: id,
      zone: zone
    } do
      scale_time(@broodlab_share)
      guid = in_broodlab(zone, id)
      controller = console(zone, @controller)
      Instance.activate_unit(zone, guid, controller.entity.guid)
      stop_clock(zone, 3_000)
      assert next_wave() == {172, 0}
      refute controller.entity.guid in Instance.hidden_units(zone, guid)
      trigger(zone, "PathHoldout", :on_timer, [:time_up, nil])
      assert eventually(fn -> objectives(id, @terminated) == [1, 1, 0] end, @patience)
      refute controller.entity.guid in Instance.hidden_units(zone, guid)
    end

    test "a lost one starts again at the controller for who has used it", %{id: id, zone: zone} do
      scale_time(@broodlab_share)
      guid = in_broodlab(zone, id)
      Instance.activate_unit(zone, guid, console(zone, @controller).entity.guid)
      stop_clock(zone, 3_000)
      assert next_wave() == {172, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {172, @fail_death}
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      assert next_wave() == {172, 0}
    end
  end

  describe "Ravenous Dusk" do
    setup :zone

    test "arming the charge starts it: four ghouls, two ghouls and a wight, then the malignant",
         %{id: id, zone: zone} do
      scale_time(0.2)
      save(id, @dusk, 1, [0, 0, 0])

      guid =
        hardy(zone, connection(),
          id: id,
          position: @at_charge,
          character: [level: 14],
          health: 5_000_000
        )

      # Walking up to the charge did the step before (reports 1197, 2170).
      Instance.player_moved(zone, guid, QuestHoldouts.get(@dusk_step).position, nil)
      Process.sleep(3_000)
      assert objectives(id, @dusk) == [0, 0, 0]
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}

      [charge] = creatures_of(zone, @charge, @at_charge, 15.0)
      Instance.activate_unit(zone, guid, charge.entity.guid)
      stop_clock(zone, 3_000)

      for {wave, expected} <- [
            {0, %{@ghoul => 4}},
            {1, %{@ghoul => 2, @wight => 1}},
            {2, %{@malignant => 1}}
          ] do
        assert next_wave() == {334, wave}

        units =
          wave_units(zone, [@ghoul, @wight, @malignant], expected |> Map.values() |> Enum.sum())

        assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected
        assert Enum.at(objectives(id, @dusk), 1) == 0

        # (the charge stays where it is all through the fight, as in the recording)
        refute charge.entity.guid in Instance.hidden_units(zone, guid)

        # On the floor the marker stands on: the terrain is 6.7 m under it here (BezgelorData.Terrain).
        {_, floor, _} = QuestHoldouts.get(@dusk_step).position
        assert Enum.all?(units, &(abs(elem(&1.spawn_position, 1) - floor) < 0.5))
        kill(zone, units, guid)
      end

      assert ending() == {334, @success}

      assert eventually(fn -> match?([1, 1 | _], objectives(id, @dusk)) end, @patience),
             inspect(objectives(id, @dusk))

      assert script_errors(zone) == []
    end
  end

  describe "Gallow's Departed" do
    setup :zone

    # The recording (Menelamdir, part 9, from 31:30) starts it by talking to Chronicler Holt. The marker, at the coffin
    # 6 m from him, did the step (reports 1738, 2218).
    test "standing at the coffin neither does the step nor starts it; talking to Holt does, and three waves come",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = mourner(zone, id)
      Process.sleep(3_000)
      assert objectives(id, @memorial) == [0]
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}

      talk_to_holt(zone, guid)
      stop_clock(zone, 3_000)

      assert %{event: 92, mode: 2, wave: 0xFFFFFFFF} =
               status(await_packet(:server_path_soldier_holdout_status, @patience))

      for {index, expected} <- [
            {1, %{@carver => 2, @pounder => 1}},
            {2, %{@gunner => 1, @carver => 2}},
            {3, %{@breaker => 1, @carver => 2}}
          ] do
        # (the event's waves are numbered 1, 2, 3: the client counts the numbers up to the one sent, 0x140616cf0)
        assert next_wave() == {92, index}
        units = throgs(zone, 3)
        assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected
        assert objectives(id, @memorial) == [0], "wave #{index}"
        kill(zone, units, guid)
      end

      assert ending() == {92, @success}
      assert eventually(fn -> objectives(id, @memorial) == [1] end, @patience)
      assert script_errors(zone) == []
    end

    test "the attackers run in from far off, each wave from three of the same four points", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = mourner(zone, id)
      talk_to_holt(zone, guid)

      # (and the area check every 2 s: the attackers are sent when they come in, the third wave's too)
      stop_clock(zone, 1_500)
      {mx, _, mz} = QuestHoldouts.get(@memorial_step).position

      for expected <- [
            [{@carver, :north}, {@carver, :south}, {@pounder, :southeast}],
            [{@gunner, :north}, {@carver, :south}, {@carver, :southwest}],
            [{@breaker, :north}, {@carver, :south}, {@carver, :southeast}]
          ] do
        _ = next_wave()
        units = throgs(zone, 3)
        assert targets(units) == [guid]

        from =
          for u <- units, {x, _, z} = u.spawn_position do
            assert :math.sqrt((x - mx) ** 2 + (z - mz) ** 2) > 25.0

            side =
              cond do
                z < mz - 25 -> :north
                z > mz + 25 -> :south
                x > mx -> :southeast
                true -> :southwest
              end

            {u.entity.creature_id, side}
          end

        assert Enum.sort(from) == Enum.sort(expected)
        kill(zone, units, guid)
      end
    end

    # A player on the step can stand up to 80 m from the coffin, and the points are up to 39 m from it: the south
    # attacker of the first wave reaches a player 55 m north of the coffin and does not turn back on the way.
    test "an attacker from a far point reaches a player on the far side of the coffin", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = mourner(zone, id)
      talk_to_holt(zone, guid)
      stop_clock(zone, 3_000)
      {cx, cy, cz} = coffin()
      far = {cx, BezgelorData.Terrain.height_at(51, cx, cz - 55.0) || cy, cz - 55.0}
      Instance.player_moved(zone, guid, far, nil)
      assert next_wave() == {92, 1}
      [south] = for c <- throgs(zone, 3), elem(c.spawn_position, 2) > cz + 25.0, do: c

      reached =
        eventually(
          fn ->
            [c] =
              for c <- creatures_of(zone, @carver, far, 200.0),
                  c.entity.guid == south.entity.guid,
                  do: c

            send(self(), {:carver, c.ai.state})
            now = System.monotonic_time(:millisecond)
            distance(CreatureCombat.current_position(c, now), far) <= 8.0
          end,
          @patience
        )

      states = Enum.dedup(collect_states([]))
      assert reached, inspect(states)
      refute :evade in states, inspect(states)
    end

    test "the last wave's attackers come 5 s after it is announced, and it is not won before they are dead",
         %{
           id: id,
           zone: zone
         } do
      assert Holdout.wave_delay_ms(QuestHoldouts.get(@memorial_step), 2) == 5_000
      scale_time(0.2)
      guid = mourner(zone, id)
      talk_to_holt(zone, guid)
      assert next_wave() == {92, 1}
      kill(zone, throgs(zone, 3), guid)
      assert next_wave() == {92, 2}
      left = throgs(zone, 3)
      # The second wave outlives the clock's 40 s (8 s here) and dies once the third is announced.
      assert next_wave() == {92, 3}
      kill(zone, left, guid)
      refute_receive {:sent, :server_path_soldier_holdout_end, _, _}, 500
      units = throgs(zone, 3)
      log = Instance.scripts(zone, :log)

      announced =
        Enum.find(
          log,
          &match?({:packet, _, %ServerPathSoldierHoldOutNextWave{wave_index: 3}}, &1.action)
        )

      came = Enum.find(log, &match?({:spawn, @breaker, _, _}, &1.action))
      # (1 s here: the zone was told to wait that long, and a busy one can be later with it)
      assert_action(zone, {:timer, {:attackers, 2, 1_000}, 1_000, _})
      assert came.at - announced.at >= 950
      kill(zone, units, guid)
      assert ending() == {92, @success}
    end

    test "Holt speaks to a player who comes up, the mourners cry out, and Holt goes on after the victory",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = mourner(zone, id)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 184_251}}, @patience)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 194_356}}, @patience)
      refute said?(zone, 174_737)

      talk_to_holt(zone, guid)
      stop_clock(zone, 3_000)
      # (a bubble only: the recording's chat does not have them)
      assert eventually(fn -> cried?(zone, 174_760) end, @patience)
      assert eventually(fn -> cried?(zone, 174_761) end, @patience)
      assert eventually(fn -> cried?(zone, 174_762) end, @patience)

      for _ <- 1..3 do
        _ = next_wave()
        kill(zone, throgs(zone, 3), guid)
      end

      assert ending() == {92, @success}
      assert eventually(fn -> cried?(zone, 193_028) end, @patience)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 174_737}}, @patience)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 193_103}}, @patience)
    end

    test "Holt has nothing to say to a player without the step, nor while it is fought", %{
      id: id,
      zone: zone
    } do
      scale_time(0.05)
      save(id, @memorial, 2, [1])

      hardy(zone, connection(),
        id: id,
        position: coffin(),
        character: [level: 10],
        health: 5_000_000
      )

      Process.sleep(2_500)
      refute said?(zone, 184_251)

      first = id + 1
      on_exit(fn -> MemoryStore.reset(first) end)
      guid = mourner(zone, first, {4051.0, -1054.0, -3890.0})
      talk_to_holt(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
      # (its time limit is 9 s here, and a slow machine can need as long to get this far)
      hold_timers(zone, run.id)
      Instance.player_moved(zone, guid, coffin(), nil)
      assert eventually(fn -> noticed(zone) == [guid] end, @patience)
      Process.sleep(500)
      assert script(zone, "PathHoldout")
      refute said?(zone, 184_251)
    end

    test "a player who comes up while it is fought is not greeted once it is over", %{
      id: id,
      zone: zone
    } do
      scale_time(0.5)
      guid = mourner(zone, id, {4051.0, -1054.0, -3890.0})
      talk_to_holt(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
      Instance.player_moved(zone, guid, coffin(), nil)
      assert eventually(fn -> noticed(zone) == [guid] end, @patience)
      Instance.scripts(zone, {:trigger, run.id, :on_signal, [:cancel, nil]})
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      # (the second line of a greeting is due 2.1 s after it)
      Process.sleep(2_600)
      refute said?(zone, 184_251)
      refute said?(zone, 194_356)
    end

    test "a greeting stops when the holdout starts", %{id: id, zone: zone} do
      guid = mourner(zone, id)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 184_251}}, @patience)
      talk_to_holt(zone, guid)
      assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
      # (its second line is due 4.25 s after the first)
      Process.sleep(4_600)
      assert script(zone, "PathHoldout")
      refute said?(zone, 194_356)
    end

    test "Holt greets once when players come up one after another", %{id: id, zone: zone} do
      first = mourner(zone, id)
      assert_action(zone, {:say, {:creature_id, @holt}, {:text_id, 184_251}}, @patience)
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      second = mourner(zone, other)

      assert eventually(
               fn -> Enum.sort(noticed(zone)) == Enum.sort([first, second]) end,
               @patience
             )

      Process.sleep(300)
      assert Enum.count(actions(zone), &match?({_, {:say, _, {_, 184_251}}}, &1)) == 1
    end

    # The town's bank (a Personal Depositron at this place) is 22 m from where the northern attacker comes in, the
    # coffin 33 m.
    test "the attackers come for who takes part, not for somebody nearer to where they come in",
         %{id: id, zone: zone} do
      guid = mourner(zone, id)
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)

      hardy(zone, connection(),
        id: other,
        position: {4068.3, -1051.8, -3949.5},
        character: [level: 10],
        health: 5_000_000
      )

      talk_to_holt(zone, guid)
      assert next_wave() == {92, 1}
      assert for(c <- throgs(zone, 3), uniq: true, do: c.ai.target_guid) == [guid]
    end

    # The client never plays the mourners' own cower (Creature2 animation 5555): its prerequisite, type 126, is always
    # false there (0x1404a3dae -> 0x140001ba0), and an emote does not show over the animation four of them have instead.
    # The recording's mourners do not cower before the fight.
    test "the mourners cower and weep from the first wave on, and stand up one after another once it is over",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = mourner(zone, id)
      assert cowering(zone) == []
      talk_to_holt(zone, guid)
      stop_clock(zone, 3_000)
      assert next_wave() == {92, 1}
      assert eventually(fn -> cowering(zone) == @citizens end, @patience)
      # (nobody before the wave is announced)
      log = actions(zone)

      announced =
        Enum.find_index(log, &match?({_, {:packet, _, %ServerPathSoldierHoldOutNextWave{}}}, &1))

      first = Enum.find_index(log, &match?({_, {:apply_aura, {:creature_id, _}, _}}, &1))
      assert announced < first
      assert eventually(fn -> posed(zone) == @citizens end, @patience)
      kill(zone, throgs(zone, 3), guid)

      for _ <- 2..3 do
        _ = next_wave()
        kill(zone, throgs(zone, 3), guid)
      end

      assert risen(zone) == []
      assert ending() == {92, @success}
      assert eventually(fn -> Enum.sort(risen(zone)) == @citizens end, @patience)
      assert List.last(risen(zone)) == 17_753
      assert eventually(fn -> posed(zone) == [] end, @patience)
      assert script_errors(zone) == []
    end

    test "Holt cannot be used while it runs, and can again once it is lost", %{id: id, zone: zone} do
      scale_time(0.05)
      guid = mourner(zone, id)
      [holt] = creatures_of(zone, @holt, coffin(), 15.0)
      talk_to_holt(zone, guid)
      stop_clock(zone)
      assert in_use() == {holt.entity.guid, 1}
      assert next_wave() == {92, 1}
      assert eventually(fn -> posed(zone) == @citizens end, @patience)
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert in_use() == {holt.entity.guid, 0}
      # (the mourners stand up after a defeat too)
      assert eventually(fn -> posed(zone) == [] end, @patience)
    end

    test "Holt is in use for a player who joins, and free for one who goes away", %{
      id: id,
      zone: zone
    } do
      guid = mourner(zone, id)
      [holt] = creatures_of(zone, @holt, coffin(), 15.0)
      talk_to_holt(zone, guid)
      assert in_use() == {holt.entity.guid, 1}
      test = self()
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      relay = spawn_link(fn -> relay(test) end)
      second = mourner(zone, other, coffin(), connection(relay))
      assert_receive {:other, {:sent, :server_unit_in_use, joined, _}}, @patience
      assert in_use_of(joined) == {holt.entity.guid, 1}
      Instance.player_moved(zone, second, {4051.0, -1054.0, -3820.0}, nil)
      assert_receive {:other, {:sent, :server_unit_in_use, away, _}}, @patience
      assert in_use_of(away) == {holt.entity.guid, 0}
    end

    test "a lost one waits for Holt to be talked to again", %{id: id, zone: zone} do
      scale_time(0.05)
      guid = mourner(zone, id)
      talk_to_holt(zone, guid)
      stop_clock(zone)
      assert next_wave() == {92, 1}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {92, @fail_death}
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      refute_receive {:sent, :server_path_soldier_hold_out_next_wave, _, _}, 3_500
      # (nobody thanks for a defence that was lost)
      refute said?(zone, 174_737)
      talk_to_holt(zone, guid)
      assert next_wave() == {92, 1}
    end
  end

  describe "Last One In, Shut the Door" do
    setup :zone

    # The steps' marker, WorldLocation2 37190, is the Exo-Lab's entrance, 160 m above the room.
    test "each defence is fought round the console it starts with, on the floor there", %{
      zone: zone
    } do
      for {step, console, _, _} <- [@first_console, @second_console] do
        h = QuestHoldouts.get(step)
        assert h.start == {:use, console}
        refute h.at_marker?
        {x, floor, z} = h.position
        [%{entity: %{position: {cx, cy, cz}}}] = creatures_of(zone, console, h.position, 5.0)
        assert_in_delta x, cx, 0.1
        assert_in_delta z, cz, 0.1
        # (it hangs on a pillar)
        assert_in_delta cy - floor, 2.2, 0.8
      end

      assert QuestHoldouts.get(@gate_step).at_marker?
    end

    # The recording (TheRealLink, part 18, from 24:01): both defences are the same two waves.
    test "using a console starts its two waves, a scientist and two probes, then an Augmentor", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = in_exo_lab(zone, id, @first_console, [1, 0, 0, 0, 0])
      hold_check(zone)

      for {{_, _, event, _} = console, before, done} <- [
            {@first_console, [1, 1, 0, 0, 0], [1, 1, 1, 0, 0]},
            {@second_console, [1, 1, 1, 1, 0], [1, 1, 1, 1, 1]}
          ] do
        Instance.player_moved(zone, guid, beside(console), nil)
        use_console(zone, guid, console)
        stop_clock(zone, 3_000)

        assert %{event: ^event, mode: 2, wave: 0xFFFFFFFF} =
                 status(await_packet(:server_path_soldier_holdout_status, @patience))

        assert next_wave() == {event, 0}
        units = security(zone, console, 3)

        assert Enum.frequencies_by(units, & &1.entity.creature_id) == %{
                 @scientist => 1,
                 @probe => 2
               }

        assert Enum.all?(units, &(abs(Map.get(&1, :leash_range, 0.0) - leash(console)) < 0.01)),
               inspect(Enum.map(units, &Map.get(&1, :leash_range)))

        kill(zone, units, guid)
        assert next_wave() == {event, 1}
        units = security(zone, console, 1)
        assert [%{entity: %{creature_id: @augmentor}} = augmentor] = units
        assert_in_delta Map.get(augmentor, :leash_range, 0.0), leash(console), 0.01
        assert objectives(id, @exo_lab) == before
        kill(zone, units, guid)
        assert ending() == {event, @success}
        assert eventually(fn -> objectives(id, @exo_lab) == done end, @patience)
      end

      assert script_errors(zone) == []
    end

    test "the attackers come in before the door's force field, on the floor that rises to it", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)

      for {{step, _, _, {dx, dz}} = console, i, progress} <- [
            {@first_console, 0, [1, 0, 0, 0, 0]},
            {@second_console, 1, [1, 1, 1, 0, 0]}
          ] do
        on_exit(fn -> MemoryStore.reset(id + i) end)
        guid = in_exo_lab(zone, id + i, console, progress)
        use_console(zone, guid, console)
        stop_clock(zone, 3_000)
        {px, floor, pz} = QuestHoldouts.get(step).position

        for count <- [3, 1] do
          units = security(zone, console, count)

          for u <- units, {x, y, z} = u.spawn_position do
            assert :math.sqrt((x - dx) ** 2 + (z - dz) ** 2) < 19.0
            assert :math.sqrt((x - px) ** 2 + (z - pz) ** 2) > 10.0
            # (the terrain over the lab says nothing of its floor)
            assert_in_delta y - floor, 2.5, 1.0
          end

          places = for u <- units, do: u.spawn_position
          for a <- places, b <- places, a != b, do: assert(distance(a, b) > 2.5)
          kill(zone, units, guid)
        end
      end
    end

    test "the second wave is announced 5 s after the first is dead, and its Augmentor comes 5 s later" do
      for {step, _, _, _} <- [@first_console, @second_console] do
        h = QuestHoldouts.get(step)
        assert Holdout.initial_delay_ms(h) == 3_000
        assert Holdout.clear_pause_ms(h) == 5_000
        assert for(i <- 0..1, do: Holdout.wave_delay_ms(h, i)) == [0, 5_000]
      end
    end

    test "a console used out of its turn starts nothing", %{id: id, zone: zone} do
      scale_time(0.05)

      for {{console, progress}, i} <-
            Enum.with_index([
              {@second_console, [1, 1, 0, 0, 0]},
              {@first_console, [1, 1, 1, 0, 0]},
              {@second_console, [1, 1, 1, 1, 1]}
            ]) do
        on_exit(fn -> MemoryStore.reset(id + i) end)

        guid = in_exo_lab(zone, id + i, console, progress)
        use_console(zone, guid, console)
      end

      # (using one takes a cast of 2 s)
      refute_receive {:sent, :server_path_soldier_holdout_status, _, _}, 4_500
      assert script(zone, "PathHoldout") == nil
    end

    # ("(Optional) Enter the Exo-Lab's main corridor")
    test "the optional step before it is not asked for, neither to start it nor to start it again",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.05)
      guid = in_exo_lab(zone, id, @first_console, [0, 0, 0, 0, 0])
      hold_check(zone)
      use_console(zone, guid, @first_console)
      stop_clock(zone)
      assert next_wave() == {97, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {97, @fail_death}
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      # (the rest after the last one is 0.5 s here)
      Process.sleep(600)
      check(zone)
      assert next_wave() == {97, 0}
    end

    # In the recording it hangs there all through the fight and after it; the server took it from the view of who had
    # used it, as a unit with nothing left for them.
    test "the console stays in view, red before and after its defence, green while it runs", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      conn = connection()
      guid = in_exo_lab(zone, id, @first_console, [1, 0, 0, 0, 0], conn)
      [console] = creatures_of(zone, 18_341, beside(@first_console), 5.0)
      CreatureViewers.add(console.entity.guid, conn)
      on_exit(fn -> CreatureViewers.remove(console.entity.guid, conn) end)
      assert eventually(fn -> screen(zone, @first_console) == 4 end, @patience)
      use_console(zone, guid, @first_console)
      stop_clock(zone, 3_000)
      assert stand_state() == {console.entity.guid, 3}
      assert next_wave() == {97, 0}
      assert screen(zone, @first_console) == 3
      refute console.entity.guid in Instance.hidden_units(zone, guid)
      kill(zone, security(zone, @first_console, 3), guid)
      kill(zone, security(zone, @first_console, 1), guid)
      assert ending() == {97, @success}
      assert stand_state() == {console.entity.guid, 4}
      assert eventually(fn -> screen(zone, @first_console) == 4 end, @patience)
      refute console.entity.guid in Instance.hidden_units(zone, guid)
    end

    test "a lost one starts again at the console, or when it is used again", %{id: id, zone: zone} do
      scale_time(0.05)
      guid = in_exo_lab(zone, id, @first_console, [1, 1, 0, 0, 0])
      stop_clock(zone)
      assert next_wave() == {97, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {97, @fail_death}
      assert eventually(fn -> security(zone, @first_console) == [] end, @patience)
      assert screen(zone, @first_console) == 4
      hold_check(zone)
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      use_console(zone, guid, @first_console)
      assert next_wave() == {97, 0}
    end

    test "a player in the room who has not used the console yet does not take part", %{
      id: id,
      zone: zone
    } do
      guid = in_exo_lab(zone, id, @first_console, [1, 0, 0, 0, 0])
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      test = self()
      relay = spawn_link(fn -> relay(test) end)
      second = in_exo_lab(zone, other, @first_console, [1, 0, 0, 0, 0], connection(relay))
      use_console(zone, guid, @first_console)
      _ = await_packet(:server_path_soldier_holdout_status, @patience)
      refute_receive {:other, {:sent, :server_path_soldier_holdout_status, _, _}}, 3_000

      # Using it counts the step, and the run that is on takes them in.
      use_console(zone, second, @first_console)
      assert_receive {:other, {:sent, :server_path_soldier_holdout_status, _, _}}, @patience
    end

    test "the console says what it does, and the green Caretaker that it is over", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = in_exo_lab(zone, id, @first_console, [1, 0, 0, 0, 0])

      for {{_, creature, _, _} = console, line, green} <- [
            {@first_console, 201_666, 23_584},
            {@second_console, 201_667, 23_585}
          ] do
        Instance.player_moved(zone, guid, beside(console), nil)
        assert bubbles(zone, [creature, green]) == []
        use_console(zone, guid, console)
        stop_clock(zone, 3_000)
        # (bubbles: the recording's chat has neither)
        assert eventually(fn -> bubbles(zone, [creature]) == [{creature, line}] end, @patience)
        kill(zone, security(zone, console, 3), guid)
        units = security(zone, console, 1)
        assert bubbles(zone, [green]) == []
        kill(zone, units, guid)
        assert eventually(fn -> bubbles(zone, [green]) == [{green, 199_124}] end, @patience)
      end
    end

    # In the recording before the console is used and all through the fight, every 6 to 14 s.
    test "the red Caretaker mutters while a player whose defence is not done is near, and only then",
         %{id: id, zone: zone} do
      scale_time(0.01)
      guid = in_exo_lab(zone, id, @first_console, [1, 1, 1, 0, 0])
      Process.sleep(4_500)
      assert muttered(zone) == []

      Instance.player_moved(zone, guid, beside(@second_console), nil)
      assert eventually(fn -> length(muttered(zone)) >= 2 end, @patience)

      assert Enum.all?(muttered(zone), fn {who, text} ->
               who == 23_583 and text in 199_108..199_117
             end)
    end

    test "the red Caretaker keeps the pause between two of its lines", %{id: id, zone: zone} do
      scale_time(0.01)
      _ = in_exo_lab(zone, id, @second_console, [1, 1, 1, 0, 0])
      hold_check(zone)
      check(zone)
      Process.sleep(100)
      # (the pause after this line is 6 to 9 s)
      Application.put_env(:bezgelor_world, :holdout_time_scale, 1.0)
      said = length(muttered(zone))
      # The zone takes its now for the next line between these two readings of the test's clock.
      before = System.monotonic_time(:millisecond)
      check(zone)
      assert length(muttered(zone)) == said + 1
      due = script_state(zone, "QuestHoldouts").mutters[23_583]
      later = System.monotonic_time(:millisecond)
      assert due >= before + 6_000 and due <= later + 9_000, inspect({due - before, due - later})
      check(zone)
      assert length(muttered(zone)) == said + 1
    end

    test "the red Caretaker goes on muttering while its defence is fought", %{id: id, zone: zone} do
      scale_time(0.05)
      _ = in_exo_lab(zone, id, @second_console, [1, 1, 1, 1, 0])
      hold_check(zone)
      check(zone)
      assert script(zone, "PathHoldout")
      said = length(muttered(zone))
      Process.sleep(500)
      check(zone)
      assert script(zone, "PathHoldout")
      assert length(muttered(zone)) == said + 1
    end

    test "the green Caretakers stand where the red ones do, each shown once its defence is won" do
      {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(51)
      gate = &BezgelorWorld.Zone.VisibilityGates.gate/1

      # {red, green, red's gate, green's gate}: objective 2 or 4 not done / done.
      for {red, green, red_gate, green_gate} <- [
            {23_582, 23_584, 7836, 7838},
            {23_583, 23_585, 7837, 7839}
          ] do
        assert [red_at] = for(d <- defs, d.creature_id == red, do: d)
        assert [green_at] = for(d <- defs, d.creature_id == green, do: d)

        assert Enum.zip_with(red_at.position, green_at.position, &abs(&1 - &2)) |> Enum.max() <
                 0.01

        assert gate.(red) == red_gate
        assert gate.(green) == green_gate
      end
    end
  end

  describe "The Lifeblood Pool" do
    setup :zone

    # The recording (Checkpoint, part 05, from 2:12). Its marker did the step for who came to the pool (report 2156).
    test "coming to the pool neither does the step nor starts it; talking to Polovic does, and four waves come",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)

      # (from 40 m away, inside the step's marker and outside the reach of a start by standing there)
      {x, y, z} = pool()
      guid = at_the_pool(zone, id, [0, 0, 0], connection(), {x + 40.0, y, z})
      Instance.player_moved(zone, guid, pool(), nil)
      Process.sleep(2_500)
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert Enum.at(objectives(id, @pool), 2) == 0

      hold_check(zone)
      talk_to_polovic(zone, guid)
      stop_clock(zone, 3_000)

      assert %{event: 319, mode: 2, wave: 0xFFFFFFFF} =
               status(await_packet(:server_path_soldier_holdout_status, @patience))

      for {wave, expected} <- [
            {0, %{@guardian => 2}},
            {1, %{@guardian => 3}},
            {2, %{@guardian => 4}},
            {3, %{@demetra => 1}}
          ] do
        assert next_wave() == {319, wave}
        units = torine(zone, expected |> Map.values() |> Enum.sum())
        assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected
        assert Enum.at(objectives(id, @pool), 2) == 0
        kill(zone, units, guid)
      end

      assert ending() == {319, @success}
      assert eventually(fn -> Enum.at(objectives(id, @pool), 2) == 1 end, @patience)
      assert script_errors(zone) == []
    end

    test "the first Guardians come 9.5 s after they are announced, each next wave 2.7 s after the last one is dead" do
      h = QuestHoldouts.get(@pool_step)
      assert Holdout.initial_delay_ms(h) == 2_000
      assert Holdout.clear_pause_ms(h) == 2_700
      assert for(i <- 0..3, do: Holdout.wave_delay_ms(h, i)) == [9_500, 0, 0, 0]
    end

    # (the ring's four plates lie round the root in the recording)
    test "it is fought round the Godwood Root, and Polovic stands in front of it", %{zone: zone} do
      [root] = creatures_of(zone, 32_915, pool(), 5.0)
      assert distance(root.entity.position, pool()) < 1.0
      [%{spawn_position: {x, _, z}}] = creatures_of(zone, @polovic, pool(), 15.0)
      assert {Float.round(x, 1), Float.round(z, 1)} == {2082.8, -2967.7}
    end

    test "Polovic goes to the root and kneels there while it is fought, and back once it is lost",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.1)
      %{walks: [walk]} = QuestHoldouts.get(@pool_step)
      guid = at_the_pool(zone, id, [1, 0, 0])

      [%{spawn_position: home, entity: %{rotation: {yaw, _, _}}}] =
        creatures_of(zone, @polovic, pool(), 15.0)

      refute kneeling?(zone)
      talk_to_polovic(zone, guid)
      assert eventually(fn -> distance(standing(zone, @polovic), walk.to) < 0.5 end, @patience)
      assert eventually(fn -> kneeling?(zone) end, @patience)
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert eventually(fn -> not kneeling?(zone) end, @patience)
      assert eventually(fn -> distance(standing(zone, @polovic), home) < 0.5 end, @patience)
      # (and turned as she stood there)
      assert eventually(
               fn -> Enum.any?(actions(zone), &faces?(&1, @polovic, home, yaw)) end,
               @patience
             )

      # (nobody runs off after a defeat)
      assert creatures_of(zone, @polovic_copy, pool(), 60.0) == []
      assert script_errors(zone) == []
    end

    test "a lost one starts again at the root for who has spoken with Polovic", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = at_the_pool(zone, id, [1, 0, 0])
      talk_to_polovic(zone, guid)
      assert next_wave() == {319, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {319, @fail_death}
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      assert next_wave() == {319, 0}
    end

    test "what is said: at the start, as the Guardians come, as each wave falls, and by Demetra",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      %{walks: [%{look: look}]} = QuestHoldouts.get(@pool_step)
      guid = at_the_pool(zone, id, [1, 0, 0])
      talk_to_polovic(zone, guid)
      stop_clock(zone, 3_000)
      assert_action(zone, {:say, {:creature_id, @polovic}, {:text_id, 480_633}}, @patience)
      assert_action(zone, {:say, {:creature_id, @polovic}, {:text_id, 328_881}}, @patience)

      for {count, fallen} <- [{2, 1}, {3, 2}, {4, 3}] do
        units = torine(zone, count)

        if count == 2 do
          assert_action(zone, {:say, {:creature_id, @polovic}, {:text_id, 328_864}})
          # (she has run to the root by then, and turns to it)
          assert_action(zone, {:face, {:creature_id, @polovic}, ^look})
        end

        assert times_said(zone, 492_041) == fallen - 1
        kill(zone, units, guid)
        assert eventually(fn -> times_said(zone, 492_041) == fallen end, @patience)
      end

      units = torine(zone, 1)
      assert_action(zone, {:say, {:creature_id, @demetra}, {:line, 306_326}}, @patience)
      refute said?(zone, 492_042)
      kill(zone, units, guid)
      assert eventually(fn -> said?(zone, 492_042) end, @patience)
      assert times_said(zone, 492_041) == 3

      # (the last one before the step is done: who has done it no longer sees her)
      assert_action(zone, {:advance_objective, _, @pool_step, _}, @patience)
      log = actions(zone)
      said = Enum.find_index(log, &match?({_, {:say, _, {_, 492_042}}}, &1))
      done = Enum.find_index(log, &match?({_, {:advance_objective, _, @pool_step, _}}, &1))
      assert said < done
    end

    # The client hides Polovic (33231) once the step is done (prerequisite 22484), and the recording shows her run off
    # to the west: a copy of her, 36253 "Personal".
    test "after the victory a copy of Polovic appears where she knelt, speaks and runs off", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      [polovic] = QuestHoldouts.get(@pool_step).leavers
      assert polovic.creature_id == @polovic_copy
      guid = at_the_pool(zone, id, [1, 0, 0])
      talk_to_polovic(zone, guid)
      stop_clock(zone, 3_000)
      for count <- [2, 3, 4, 1], do: kill(zone, torine(zone, count), guid)
      assert ending() == {319, @success}

      # (read from its spawn: it is off again 1.4 s later)
      at = polovic.at
      assert_action(zone, {:spawn, @polovic_copy, ^at, _}, @patience)

      # (nobody can fight her, nor does she fight)
      assert_action(
        zone,
        {:set_flags, {:spawned, {:leaver, _, @polovic_copy, _}}, %{untargetable: true, passive: true}},
        @patience
      )

      # (turned to the root, as she knelt)
      assert [yaw] = for({_, {:spawn, @polovic_copy, ^at, opts}} <- actions(zone), do: opts.yaw)
      {ax, _, az} = at
      {lx, _, lz} = polovic.look
      assert_in_delta yaw, :math.atan2(-(lx - ax), -(lz - az)), 1.0e-6

      assert_action(
        zone,
        {:say, [{:spawned, {:leaver, _, @polovic_copy, _}}], {:text_id, 328_856}},
        @patience
      )

      last = List.last(polovic.path)

      assert_action(
        zone,
        {:move_to, {:spawned, {:leaver, _, @polovic_copy, _}}, ^last, _},
        @patience
      )

      # (she is gone at the end of her way)
      way =
        [polovic.at | polovic.path]
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.map(fn [a, b] -> distance(a, b) end)

      ms = round(1_000 * Enum.sum(way) / polovic.speed)

      assert eventually(
               fn -> creatures_of(zone, @polovic_copy, pool(), 200.0) == [] end,
               ms + @patience
             )

      assert script_errors(zone) == []
    end

    # Somebody there who has not done 6955 does not see Polovic (prerequisite 22484), and so does not hear her either.
    test "each of two who won sees and hears a copy of their own; somebody there who cannot see Polovic hears neither",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      on_exit(fn -> for i <- [id + 1, id + 2], do: MemoryStore.reset(i) end)
      first = at_the_pool(zone, id, [1, 0, 0], listener(:first))
      second = at_the_pool(zone, id + 1, [1, 0, 0], listener(:second))

      hardy(zone, listener(:bystander),
        id: id + 2,
        position: pool(),
        character: [level: 12],
        health: 5_000_000
      )

      talk_to_polovic(zone, first)
      stop_clock(zone, 3_000)
      for count <- [2, 3, 4], do: kill(zone, torine(zone, count), first)
      # (Demetra speaks as she comes: not once she is dead)
      units = torine(zone, 1)
      assert_action(zone, {:say, {:creature_id, @demetra}, {:line, 306_326}}, @patience)
      kill(zone, units, first)

      assert eventually(
               fn -> length(creatures_of(zone, @polovic_copy, pool(), 20.0)) == 2 end,
               @patience
             )

      copies = creatures_of(zone, @polovic_copy, pool(), 20.0)
      assert Enum.sort(for(c <- copies, do: c.spawn_def.only_for)) == Enum.sort([first, second])
      assert_action(zone, {:say, [{:spawned, _}, {:spawned, _}], {:line, 328_857}}, @patience)

      # (Polovic's lines and the copy's 328856 in the chat, its 328857 as a bubble)
      heard = Enum.sort([text(328_856) | Enum.map(@polovic_lines, &text/1)])

      for who <- [:first, :second] do
        assert eventually(fn -> Enum.count(bubbles(who), &(&1 == 328_857)) == 1 end, @patience),
               "#{who}"

        assert eventually(fn -> Enum.sort(chat_texts(who)) == heard end, @patience),
               "#{who}: #{inspect(chat_texts(who))}"
      end

      assert 306_326 in bubbles(:bystander)
      refute 328_857 in bubbles(:bystander)
      assert chat_texts(:bystander) == []
    end
  end

  describe "Treacherous Territory" do
    @describetag world: 22
    setup :zone

    test "examining the spirit-walker plays the cutscene and brings the High Priest; four waves do the step", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = at_the_walker(zone, id)
      # (standing beside him neither does the step nor starts it)
      check(zone)
      assert noticed(zone, @territory_step) == [guid]
      refute script(zone, "PathHoldout")
      assert objectives(id, @territory) == [0]
      assert creatures_of(zone, @high_priest, territory(), 60.0) == []

      examine(zone, guid)
      stop_clock(zone, 3_000)
      assert_action(zone, {:cinematic, ^guid, BezgelorWorld.Cinematic.TreacherousTerritory}, @patience)

      # (there before the cutscene that shows him)
      log = actions(zone)
      came = Enum.find_index(log, &match?({_, {:spawn, @high_priest, _, _}}, &1))
      played = Enum.find_index(log, &match?({_, {:cinematic, _, _}}, &1))
      assert came < played

      waves = [
        %{@mist_dancer => 2},
        %{@mist_dancer => 1, @hydroguard => 1},
        %{@wave_caller => 1, @hydroguard => 1},
        %{@mist_dancer => 1, @wave_caller => 1, @hydroguard => 1}
      ]

      for {wave, i} <- Enum.with_index(waves) do
        assert next_wave() == {285, i}
        units = stormseekers(zone, Enum.sum(Map.values(wave)))
        assert Enum.frequencies_by(units, & &1.entity.creature_id) == wave
        assert objectives(id, @territory) == [0], "wave #{i}"
        kill(zone, units, guid)
      end

      assert ending() == {285, @success}
      assert eventually(fn -> objectives(id, @territory) == [1] end, @patience)

      # His words, and then he is gone.
      for text <- [261_955, 339_072],
          do: assert_action(zone, {:say, _priest, {:text_id, ^text}}, @patience)

      assert_action(zone, {:visual_effect, {:spawned, {:leaver, _, @high_priest, _}}, 14_956}, @patience)
      assert eventually(fn -> creatures_of(zone, @high_priest, territory(), 60.0) == [] end, @patience)
      assert script_errors(zone) == []
    end

    test "the High Priest looks on: nobody hurts him and he fights nobody", %{id: id, zone: zone} do
      scale_time(0.2)
      guid = at_the_walker(zone, id)
      examine(zone, guid)
      stop_clock(zone, 3_000)
      stormseekers(zone, 2)

      [priest] = creatures_of(zone, @high_priest, territory(), 60.0)
      assert %{passive: true, invulnerable: true} = priest.script_flags
      # (turned to the spirit-walker)
      {{x, _, z}, {px, _, pz}} = {territory(), priest.entity.position}
      {yaw, _, _} = priest.spawn_def.rotation
      assert_in_delta yaw, :math.atan2(-(x - px), -(z - pz)), 0.01

      damage(zone, priest.entity.guid, guid, 10_000_000)
      [after_hit] = creatures_of(zone, @high_priest, territory(), 60.0)
      assert after_hit.entity.health == priest.entity.health
      assert after_hit.ai.target_guid == nil
    end

    test "examined again while it runs, nothing starts anew; once it is lost the High Priest goes at once", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = at_the_walker(zone, id)
      examine(zone, guid)
      stop_clock(zone, 3_000)
      stormseekers(zone, 2)
      [priest] = creatures_of(zone, @high_priest, territory(), 60.0)

      examine_at_once(zone, guid)
      stormseekers(zone, 2)
      assert [same] = creatures_of(zone, @high_priest, territory(), 60.0)
      assert same.entity.guid == priest.entity.guid
      assert Enum.count(actions(zone), &match?({_, {:cinematic, _, _}}, &1)) == 1

      {x, y, z} = territory()
      Instance.update_entity(zone, guid, &%{&1 | position: {x + 200.0, y, z}})
      assert ending() == {285, @fail_leave}
      assert eventually(fn -> creatures_of(zone, @high_priest, territory(), 60.0) == [] end, @patience)

      # (it can be started again, with him and the cutscene)
      Instance.update_entity(zone, guid, &%{&1 | position: {x, y, z}})
      examine(zone, guid)
      assert eventually(fn -> length(creatures_of(zone, @high_priest, territory(), 60.0)) == 1 end, @patience)
    end

    test "everybody on the step who is near sees the cutscene; the vanishing stays with who can see him", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      on_exit(fn -> for i <- [id + 1, id + 2], do: MemoryStore.reset(i) end)
      guid = at_the_walker(zone, id, listener(:first))
      other = at_the_walker(zone, id + 1, listener(:second))
      {x, y, z} = territory()
      far = at_the_walker(zone, id + 2, listener(:far))
      Instance.update_entity(zone, far, &%{&1 | position: {x + 300.0, y, z}})

      examine_at_once(zone, guid)
      stop_clock(zone, 3_000)
      for who <- [guid, other], do: assert_action(zone, {:cinematic, ^who, _}, @patience)
      refute Enum.any?(actions(zone), &match?({_, {:cinematic, ^far, _}}, &1))

      win(zone, guid)
      assert_action(zone, {:visual_effect, {:spawned, {:leaver, _, @high_priest, _}}, 14_952}, @patience)

      for who <- [:first, :second],
          do: assert(eventually(fn -> length(packets(who, :server_cinematic_visual_effect_add)) >= 3 end, @patience), "#{who}")

      assert packets(:far, :server_cinematic_visual_effect_add) == []
    end

    test "one started just after a victory has its own High Priest, whom the last one's end leaves alone", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      guid = at_the_walker(zone, id)
      other = at_the_walker(zone, id + 1)
      {x, y, z} = territory()
      Instance.update_entity(zone, other, &%{&1 | position: {x + 100.0, y, z}})
      examine_at_once(zone, guid)
      stop_clock(zone, 3_000)

      # (the victory's line at 5 s and the going at 9.1 s are still to come when the second one starts)
      win(zone, guid, fn -> scale_time(1.0) end)
      assert ending() == {285, @success}
      left = {:leaver, @territory_step, @high_priest, :everybody}
      line = {:line, @territory_step, Enum.find_index(QuestHoldouts.get(@territory_step).lines, &(&1.text_id == 339_072))}
      timers = script(zone, "QuestHoldouts").timers
      assert left in timers and line in timers
      [first] = creatures_of(zone, @high_priest, territory(), 60.0)

      Instance.update_entity(zone, other, &%{&1 | position: {x, y, z}})
      examine_at_once(zone, other)
      assert [second] = creatures_of(zone, @high_priest, territory(), 60.0)
      assert second.entity.guid != first.entity.guid
      timers = script(zone, "QuestHoldouts").timers
      refute left in timers
      refute line in timers
    end

    test "one spirit-walker is in view: the one to examine until the step is done, then the one to talk to", %{
      zone: zone
    } do
      assert [start] = creatures_of(zone, @walker, territory(), 1.0)
      assert [later] = creatures_of(zone, @walker_after, territory(), 1.0)
      assert start.entity.position == later.entity.position
      assert start.spawn_def.rotation == later.spawn_def.rotation

      {world, instance} = zone
      creatures = GenServer.call(Instance.via_tuple(world, instance), :get_state).zone_creatures

      seen = fn state, progress ->
        quests = %{
          6588 => %{id: 6588, state: 3, flags: 0, objectives: [], reset: nil},
          @territory => %{id: @territory, state: state, flags: 0, objectives: [progress], reset: nil}
        }

        hidden = VisibilityGates.hidden(creatures, VisibilityGates.index(creatures), %QuestLog{quests: quests})
        for c <- [start, later], c.entity.guid not in hidden, do: c.entity.creature_id
      end

      assert seen.(1, 0) == [@walker]
      assert seen.(2, 1) == [@walker_after]
    end
  end

  describe "Trial of Strength" do
    @describetag world: 22
    setup :zone

    # The captures were taken during a trial: three Aspirants, a Petitioner and the ring stood there for good.
    test "nobody stands in the arena before it, and neither the accept nor the arena does the step",
         %{
           id: id,
           zone: zone
         } do
      guid = challenger(zone, id, [])
      accept(zone, guid, @trial)
      # (a marker counts when who stands in it moves)
      {x, y, z} = arena()
      Instance.player_moved(zone, guid, {x + 5.0, y, z}, nil)
      Process.sleep(3_000)
      assert objectives(id, @trial) == [0]
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}

      for unit <- [@aspirant, @petitioner, @ring],
          do: assert(creatures_of(zone, unit, arena(), 60.0) == [])

      assert [_sword] = creatures_of(zone, @sword, arena(), 5.0)
    end

    test "Varonia's hologram is there for who took the quest, on its table, and speaks at the accept",
         %{
           id: id,
           zone: zone
         } do
      guid = challenger(zone, id, [])
      [varonia] = creatures_of(zone, @varonia, arena(), 60.0)
      # (a captured Platform unit: the zone left it out, and she stood in the air)
      assert [%{spawn_def: %{keep_height: true, plain: true}} = table] =
               creatures_of(zone, @holotable, varonia.entity.position, 2.0)

      assert sees?(zone, guid, table)
      refute sees?(zone, guid, varonia)
      accept(zone, guid, @trial)
      assert eventually(fn -> sees?(zone, guid, varonia) end, @patience)
      assert_action(zone, {:say, {:creature_id, @varonia}, {:text_id, 443_784}}, @patience)
    end

    test "the sword starts it; one, two and two Aspirants and a Petitioner give up, and nobody dies",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = challenger(zone, id)
      grasp(zone, guid)
      stop_clock(zone, 3_000)

      left =
        for {wave, creature, count} <- [
              {0, @aspirant, 1},
              {1, @aspirant, 2},
              {2, @aspirant, 2},
              {3, @petitioner, 1}
            ] do
          assert next_wave() == {247, wave}
          units = for(c <- fighters(zone, count), do: c.entity)
          assert Enum.all?(units, &(&1.creature_id == creature))
          assert objectives(id, @trial) == [0]

          # (a hit far beyond its health)
          for %{guid: unit} <- units do
            assert {:ok, :damaged, %{remaining_health: 1}} = damage(zone, unit, guid, 10_000_000)
            unit
          end
        end

      [petitioner] = List.last(left)
      assert ending() == {247, @success}
      assert eventually(fn -> objectives(id, @trial) == [1] end, @patience)

      for unit <- [@aspirant, @petitioner, @ring],
          do: assert(creatures_of(zone, unit, arena(), 80.0) == [])

      # The last one left at the end of its own scene: the end of the run found nobody to take away.
      assert Enum.any?(actions(zone), &match?({"PathHoldout", {:despawn, ^petitioner}}, &1))
      assert script_errors(zone) == []
    end

    test "one that gives up leaves the fight, says so, is friendly and whole again, and walks out",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.5)
      guid = challenger(zone, id)
      grasp(zone, guid)
      far_away(zone, id + 1)
      [%{entity: %{guid: unit, max_health: max}}] = fighters(zone, 1)
      # (the steps up to the walk come sooner; the rest is brought by hand)
      stop_clock(zone, 1_500)
      assert eventually(fn -> creature(zone, unit).ai.state == :combat end, @patience)

      quarter = ceil(max / 4)

      assert {:ok, :damaged, _} =
               damage(zone, unit, guid, creature(zone, unit).entity.health - quarter)

      assert creature(zone, unit).ai.state == :combat
      assert {:ok, :damaged, _} = damage(zone, unit, guid, 1 + quarter - floor(max / 4))
      assert %{ai: %{state: :idle, threat_table: threat}} = creature(zone, unit)
      assert threat == %{}
      assert {:error, :invulnerable} = damage(zone, unit, guid, 100)

      assert_action(zone, {:visual_effect, ^unit, 33_461, _}, @patience)
      assert_action(zone, {:say, ^unit, "I yield! I yield!"}, @patience)
      # The kneeling goes to who is near, not to the whole of Wilderrun.
      assert_receive {:sent, :server_cinematic_visual_effect_add, _, :ok}, @patience
      refute_receive {:other, {:sent, :server_cinematic_visual_effect_add, _, _}}, 500

      assert eventually(
               fn ->
                 match?(%{entity: %{health: ^max}}, creature(zone, unit)) and
                   Faction.client_disposition(166, creature(zone, unit).entity.faction) ==
                     :friendly
               end,
               @patience
             )

      assert eventually(
               fn -> match?(%{move: %{to: {1304.6, _, -1848.9}}}, creature(zone, unit)) end,
               @patience
             )

      assert_action(zone, {:move_to, ^unit, _, 3.0}, @patience)
      # The run sends its attackers out every 2 s: not one that gave up.
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      assert creature(zone, unit).ai.state == :idle
      trigger(zone, "PathHoldout", :on_timer, [{:yield, :gone, unit}, 370_825])
      assert eventually(fn -> creature(zone, unit) == nil end, @patience)
      assert objectives(id, @trial) == [0]
    end

    # Creature2ActionText 501, the row of both, which the extracted tables do not have.
    test "what the attackers shout, and how often, is the client's" do
      assert for(c <- QuestHoldouts.get(@trial_step).cries, do: {c.on, c.creature_ids, c.chance, c.text_ids, c.distinct}) == [
               {:fight, [@aspirant, @petitioner], 100, [375_186, 375_187, 375_188, 375_189], true},
               {:kill, [@aspirant, @petitioner], 75, [375_190, 375_191, 375_192, 375_193], false}
             ]
    end

    test "each attacker shouts once as it comes, in a bubble, also when it lives to see later waves", %{id: id, zone: zone} do
      scale_time(0.2)
      guid = challenger(zone, id)
      grasp(zone, guid)
      stop_clock(zone, 3_000)
      first = for c <- fighters(zone, 1), do: c.entity.guid
      assert eventually(fn -> length(shouts(zone, first, :fight)) == 1 end, @patience)

      trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
      units = for c <- fighters(zone, 3), do: c.entity.guid
      assert eventually(fn -> length(shouts(zone, units, :fight)) == 3 end, @patience)

      # (who has had its turn gets no second one)
      trigger(zone, "PathHoldout", :on_timer, [:cries, nil])
      assert Enum.sort(for {unit, _} <- shouts(zone, units, :fight), do: unit) == Enum.sort(units)
      assert shouts(zone, units, :kill) == []
    end

    # Nine attackers and eight texts: each text is heard, and the ninth attacker says one again.
    test "the attackers of a wave shout different texts while there are any left", %{id: id, zone: zone} do
      texts = Enum.to_list(375_186..375_193)

      change_trial(fn %{waves: [first | others], cries: [fight | kill]} = h ->
        first = %{first | spawns: [{@aspirant, 9}], from: List.duplicate(hd(first.from), 9)}
        %{h | waves: [first | others], cries: [%{fight | text_ids: texts} | kill]}
      end)

      scale_time(0.2)
      guid = challenger(zone, id)
      grasp(zone, guid)
      stop_clock(zone, 3_000)
      units = for c <- fighters(zone, 9), do: c.entity.guid
      assert eventually(fn -> length(shouts(zone, units, :fight)) == 9 end, @patience)
      said = shouts(zone, units, :fight)
      assert Enum.sort(for {unit, _} <- said, do: unit) == Enum.sort(units)
      assert Enum.sort(Enum.uniq(for {_, text} <- said, do: text)) == texts
    end

    test "who kills a player says so", %{id: id, zone: zone} do
      # (sure to say so, and sure to say nothing as it comes)
      change_trial(fn h -> %{h | cries: for(c <- h.cries, do: %{c | chance: if(c.on == :kill, do: 100, else: 0)})} end)
      scale_time(0.2)
      guid = challenger(zone, id)
      grasp(zone, guid)
      stop_clock(zone, 3_000)
      [%{entity: %{guid: unit}}] = fighters(zone, 1)
      # (its health goes to 1: the next blow is the last)
      BezgelorWorld.GodMode.set(guid, false)
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1})
      assert eventually(fn -> match?([{^unit, _}], shouts(zone, [unit], :kill)) end, @patience)
      assert shouts(zone, [unit], :fight) == []
      assert ending() == {247, @fail_death}
    end
  end

  @tag :terrain
  test "nobody who comes to a victory or goes off runs under the ground" do
    for h <- QuestHoldouts.all(),
        # (inside the Godwood, 335 m below the terrain of the map)
        h.quest_id != 6995,
        leaver <- h.leavers,
        way = leaver.come ++ [leaver.at | for(p <- leaver.path, do: if(is_map(p), do: p.to, else: p))],
        {{ax, ay, az}, {bx, by, bz}} <- Enum.zip(way, tl(way)),
        t <- Enum.map(0..20, &(&1 / 20)),
        {x, y, z} = {ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t},
        ground = BezgelorData.Terrain.height_at(h.world, x, z) do
      assert y > ground - 1.0,
             "#{h.name}: #{leaver.creature_id} at #{inspect({x, y, z})}, ground #{ground}"
    end
  end

  describe "Artemis Pinned" do
    setup context, do: zone(Map.put(context, :world, 22))

    # The recording (FlamingGnats, part 36, from 4:51). Being at the marker, 12 m from Artemis Zin who gives the quest,
    # did the step at once.
    test "taking the quest beside Artemis neither does the step nor starts it; using her datachron does, and four come one by one",
         %{id: id, zone: zone} do
      scale_time(0.2)
      # (a marker is looked at as the player moves)
      guid = at_the_datachron(zone, id, @pinned_step, [0, 0, 0], connection(), 6.0)
      Instance.player_moved(zone, guid, QuestHoldouts.get(@pinned_step).position, nil)
      Process.sleep(2_500)
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert hd(objectives(id, @pinned)) == 0

      use_datachron(zone, guid, @artemis_datachron, @pinned_step)
      stop_clock(zone, 3_000)

      assert %{event: 234, mode: 2, wave: 0xFFFFFFFF} =
               status(await_packet(:server_path_soldier_holdout_status, @patience))

      for {wave, creature} <-
            Enum.with_index([@fastpaw, @fastpaw, @fastpaw, @pinned_sister], &{&2, &1}) do
        assert next_wave() == {234, wave}
        [unit] = assailants(zone, @pinned_step, 1)
        assert unit.entity.creature_id == creature
        assert hd(objectives(id, @pinned)) == 0
        kill(zone, [unit], guid)
      end

      assert ending() == {234, @success}
      assert eventually(fn -> hd(objectives(id, @pinned)) == 1 end, @patience)
      assert script_errors(zone) == []
    end

    test "the times are the client's, 9 s after a kill the next one comes, by turns from the north and the north-east" do
      h = QuestHoldouts.get(@pinned_step)

      assert %{event: 234, world: 22, start: {:use, @artemis_datachron}, clear_pause_ms: 9_000} =
               h

      assert %{initial_spawn_time: 5_000, max_time_between_waves: 45_000, max_event_time: 180_000} =
               h

      {px, _, pz} = h.position

      assert [[-1, -26], [9, -19], [-1, -26], [9, -19]] ==
               for(%{from: [{x, z}]} <- h.waves, do: [round(x - px), round(z - pz)])
    end

    # Creature2ActionText 48 of both Sisters' rows, which the extracted tables do not have.
    test "what a Sister shouts, and how often, is the client's" do
      for {step, sister} <- [{@pinned_step, @pinned_sister}, {@trap_step, @trap_sister}] do
        assert for(
                 c <- QuestHoldouts.get(step).cries,
                 do: {c.on, c.creature_ids, c.chance, c.text_ids}
               ) == [
                 {:fight, [sister], 40, [258_849, 258_850, 258_851, 258_852]},
                 {:death, [sister], 50, [253_528, 253_529, 258_853, 372_296]},
                 {:kill, [sister], 60, [253_530, 258_854, 372_308, 372_903]}
               ]
      end
    end

    test "the Sister speaks in the chat, and shouts in a bubble as she comes and as she dies", %{
      id: id,
      zone: zone
    } do
      # (every chance certain)
      %{cries: cries} =
        change_plan(@pinned_step, fn h ->
          %{h | cries: for(c <- h.cries, do: %{c | chance: 100})}
        end)

      shouts = fn on -> Enum.find(cries, &(&1.on == on)).text_ids end
      scale_time(0.2)
      guid = at_the_datachron(zone, id, @pinned_step, [0, 0, 0], listener(:player))
      use_datachron(zone, guid, @artemis_datachron, @pinned_step)
      stop_clock(zone, 3_000)
      for _ <- 1..3, do: kill(zone, assailants(zone, @pinned_step, 1), guid)
      [sister] = assailants(zone, @pinned_step, 1)
      assert_action(zone, {:say, {:creature_id, @pinned_sister}, {:text_id, 450_691}}, @patience)
      # (hers alone: the Fastpaws have no such row)
      unit = sister.entity.guid

      shouted = fn on ->
        for {_, {:say, who, {:line, t}}} <- actions(zone), t in shouts.(on), do: who
      end

      assert eventually(fn -> shouted.(:fight) == [unit] end, @patience)
      assert shouted.(:death) == []
      kill(zone, [sister], guid)
      assert eventually(fn -> shouted.(:death) == [unit] end, @patience)
      assert Enum.any?(shouts.(:death), &(&1 in bubbles(:player)))
      for t <- shouts.(:death), do: refute(text(t) in chat_texts(:player))
      assert text(450_690) in chat_texts(:player)
      # (the datachron's, over it)
      assert 437_374 in bubbles(:player)
      assert script_errors(zone) == []
    end

    test "Dorian Walker runs up at the victory; Artemis stands there still for its player and both run off after their words",
         %{id: id, zone: zone} do
      scale_time(0.2)
      %{leavers: leavers, position: place} = QuestHoldouts.get(@pinned_step)
      guid = at_the_datachron(zone, id, @pinned_step, [0, 0, 0], listener(:player))
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)

      hardy(zone, listener(:bystander),
        id: other,
        position: place,
        character: [level: 38, faction_id: 166],
        health: 5_000_000
      )

      [artemis] = creatures_of(zone, @artemis, place, 30.0)
      use_datachron(zone, guid, @artemis_datachron, @pinned_step)
      stop_clock(zone, 3_000)
      for _ <- 1..4, do: kill(zone, assailants(zone, @pinned_step, 1), guid)

      dorian = Enum.find(leavers, &(&1.creature_id == @rival_dorian))
      [first | _] = dorian.come
      assert distance(first, dorian.at) > 25.0
      assert_action(zone, {:spawn, @rival_dorian, ^first, _}, @patience)
      at = dorian.at

      assert_action(
        zone,
        {:move_to, {:spawned, {:leaver, _, @rival_dorian, _}}, ^at, _},
        @patience
      )

      # (her unit in the world goes from the view of who has done the step; the copy for them is not kept from them)
      assert eventually(fn -> unseen?(zone, guid, artemis.entity.guid) end, @patience)

      copies = fn ->
        for creature <- [@rival_dorian, @artemis | @artemis_cambots],
            copy = own_copy(zone, creature, guid, place),
            do: copy
      end

      assert eventually(fn -> length(copies.()) == 4 end, @patience)
      mine = copies.()
      assert Enum.all?(mine, &harmless?/1)

      # (the gates are read again when the player's log changes: another quest taken while the scene runs)
      assert {:ok, {:added, @gate, _}} = Instance.quest_command(zone, guid, {:add, @gate})
      hidden = Instance.hidden_units(zone, guid)
      assert artemis.entity.guid in hidden
      for copy <- mine, do: refute(copy.entity.guid in hidden)

      said = [252_552, 252_554, 252_555, 243_780]

      assert eventually(
               fn ->
                 chat_texts(:player) |> Enum.count(&(&1 in Enum.map(said, fn t -> text(t) end))) ==
                   4
               end,
               @patience
             )

      # (who is not in it hears nothing of the talk, not from the Artemis they still see either)
      assert for(t <- said, text(t) in chat_texts(:bystander), do: t) == []

      for creature <- [@rival_dorian, @artemis | @artemis_cambots],
          do:
            assert(
              eventually(fn -> own_copy(zone, creature, guid, place) == nil end, @patience),
              "#{creature}"
            )

      assert script_errors(zone) == []
    end

    test "Artemis and her cambots are there until the step is done", %{zone: zone} do
      place = QuestHoldouts.get(@pinned_step).position

      for creature <- [@artemis | @artemis_cambots],
          do: assert([_] = creatures_of(zone, creature, place, 30.0))

      log = QuestLog.new()

      for creature <- [@artemis | @artemis_cambots],
          do: assert(VisibilityGates.shown?(VisibilityGates.gate(creature), log))

      {:ok, accepted, _} = QuestLog.force_accept(log, @pinned)
      {:ok, achieved, _} = QuestLog.achieve(accepted, @pinned)

      for creature <- [@artemis | @artemis_cambots] do
        assert VisibilityGates.shown?(VisibilityGates.gate(creature), accepted)
        refute VisibilityGates.shown?(VisibilityGates.gate(creature), achieved)
      end
    end
  end

  describe "Walking into a Trap" do
    setup context, do: zone(Map.put(context, :world, 22))

    # The recording (Kirsti, part 93, from 18:40).
    test "using Dorian's datachron starts it: four come one by one, two from the south-west and two from the north; then the rendezvous is next",
         %{id: id, zone: zone} do
      scale_time(0.2)
      %{position: {px, _, pz}} = h = QuestHoldouts.get(@trap_step)
      assert %{event: 224, world: 22, clear_pause_ms: 9_000, initial_spawn_time: 5_000} = h

      assert [[-28, 19], [-28, 19], [-5, -25], [-5, -25]] ==
               for(%{from: [{x, z}]} <- h.waves, do: [round(x - px), round(z - pz)])

      guid = at_the_datachron(zone, id, @trap_step, [0, 0, 0, 0, 0], connection(), 6.0)
      Instance.player_moved(zone, guid, h.position, nil)
      Process.sleep(2_500)
      assert hd(objectives(id, @trap)) == 0
      use_datachron(zone, guid, @dorian_datachron, @trap_step)
      stop_clock(zone, 3_000)

      for {wave, creature} <-
            Enum.with_index([@fastpaw, @fastpaw, @fastpaw, @trap_sister], &{&2, &1}) do
        assert next_wave() == {224, wave}
        [unit] = assailants(zone, @trap_step, 1)
        assert unit.entity.creature_id == creature
        kill(zone, [unit], guid)
      end

      assert ending() == {224, @success}
      assert eventually(fn -> objectives(id, @trap) == [1, 0, 0, 0, 0] end, @patience)
      assert script_errors(zone) == []
    end

    test "Artemis Zin runs up at the victory; she and Dorian Walker, a copy for the player alone, speak and run off",
         %{id: id, zone: zone} do
      scale_time(0.2)
      %{leavers: leavers, position: place} = QuestHoldouts.get(@trap_step)
      guid = at_the_datachron(zone, id, @trap_step, [0, 0, 0, 0, 0], listener(:player))
      [dorian] = creatures_of(zone, @dorian, place, 30.0)
      refute unseen?(zone, guid, dorian.entity.guid)
      use_datachron(zone, guid, @dorian_datachron, @trap_step)
      stop_clock(zone, 3_000)
      for _ <- 1..4, do: kill(zone, assailants(zone, @trap_step, 1), guid)

      %{come: [first | _], at: at, look: look} =
        Enum.find(leavers, &(&1.creature_id == @rival_artemis))

      assert_action(zone, {:spawn, @rival_artemis, ^first, _}, @patience)

      assert_action(
        zone,
        {:move_to, {:spawned, {:leaver, _, @rival_artemis, _}}, ^at, _},
        @patience
      )

      assert harmless?(own_copy(zone, @rival_artemis, guid, place))

      # (turned to Dorian on his rock, and upright: at her own height)
      {_, height, _} = at
      {x, _, z} = look

      assert_action(
        zone,
        {:face, {:spawned, {:leaver, _, @rival_artemis, _}}, {^x, ^height, ^z}},
        @patience
      )

      assert eventually(fn -> unseen?(zone, guid, dorian.entity.guid) end, @patience)
      lines = for t <- [252_418, 252_419, 252_420, 241_515], do: text(t)
      assert eventually(fn -> Enum.count(chat_texts(:player), &(&1 in lines)) == 4 end, @patience)

      for creature <- [@rival_artemis, @dorian],
          do:
            assert(
              eventually(fn -> own_copy(zone, creature, guid, place) == nil end, @patience),
              "#{creature}"
            )

      assert script_errors(zone) == []
    end
  end

  describe "Sanctuary Enshrined" do
    setup :zone

    # The recording (Wintherman, 2016): the use of a stone did its step (report 2116).
    for {step, _, _, _, _} = stone <- @stones do
      @stone stone
      test "using the stone of step #{step} does not do it but starts its two waves, which do", %{id: id, zone: zone} do
        scale_time(0.2)
        {_, _, event, _, index} = @stone
        guid = at_the_stone(zone, id, @stone)
        # (standing there starts nothing)
        for _ <- 1..2, do: check(zone)
        refute script(zone, "PathHoldout")

        use_stone(zone, guid, @stone)
        stop_clock(zone, 3_000)

        # (the client's rows number them 0 and 2)
        for {wave, last} <- [{0, @huntress}, {2, @helmstriker}] do
          assert next_wave() == {event, wave}
          units = bonerazers(zone, @stone)
          assert Enum.frequencies_by(units, & &1.entity.creature_id) == %{@invader => 2, last => 1}
          assert objectives(id, @sanctuary) == [1, 0, 0, 0]
          kill(zone, units, guid)
        end

        assert ending() == {event, @success}
        done = List.replace_at([1, 0, 0, 0], index, 1)
        assert eventually(fn -> objectives(id, @sanctuary) == done end, @patience)
        assert script_errors(zone) == []
      end
    end

    test "Kaiya binds the stone while it is fought, speaks, and goes after the victory", %{id: id, zone: zone} do
      scale_time(0.2)
      [{step, stone, _, lines, _} = east | _] = @stones
      [%{at: at}] = QuestHoldouts.get(step).leavers
      guid = at_the_stone(zone, id, east)
      assert kaiyas(zone, east) == []
      use_stone(zone, guid, east)
      stop_clock(zone, 3_000)
      tag = {:leaver, step, @kaiya, :everybody}
      assert_action(zone, {:spawn, @kaiya, ^at, _}, @patience)
      assert_action(zone, {:cast, {:spawned, ^tag}, @binding, {:creature_id, ^stone}}, @patience)
      [%{entity: %{guid: kaiya}}] = kaiyas(zone, east)

      kill(zone, bonerazers(zone, east), guid)
      units = bonerazers(zone, east)
      # (the victory cuts off a line that is still to come)
      assert eventually(fn -> length(said_by(zone, kaiya)) == 3 end, @patience)
      kill(zone, units, guid)
      assert_action(zone, {:cast, {:spawned, ^tag}, @level_up_and_leave, {:spawned, ^tag}}, @patience)
      assert_action(zone, {:stop_casting, {:spawned, ^tag}}, @patience)
      # (the last one 0.3 s after the victory, and she is gone 1.1 s after it)
      assert eventually(fn -> said_by(zone, kaiya) == lines end, @patience), inspect(said_by(zone, kaiya))
      assert eventually(fn -> kaiyas(zone, east) == [] end, @patience)
      assert script_errors(zone) == []
    end

    test "a lost one sends Kaiya away; the stone stays usable and starts it again, standing there does not",
         %{id: id, zone: zone} do
      scale_time(0.2)
      [{step, creature, event, _, _} = east | _] = @stones
      guid = at_the_stone(zone, id, east)
      use_stone(zone, guid, east)
      assert next_wave() == {event, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {event, @fail_death}
      tag = {:leaver, step, @kaiya, :everybody}
      assert_action(zone, {:cast, {:spawned, ^tag}, @leave, {:spawned, ^tag}}, @patience)
      assert eventually(fn -> kaiyas(zone, east) == [] end, @patience)
      assert objectives(id, @sanctuary) == [1, 0, 0, 0]

      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      # (longer than a lost holdout rests before one starts for who stands there)
      Process.sleep(2_500)
      check(zone)
      refute script(zone, "PathHoldout")
      state = GenServer.call(via(zone), :get_state)
      assert PlayerQuests.unit_usable?(state.player_info[guid], creature, {creature, 1})

      use_stone(zone, guid, east)
      assert next_wave() == {event, 0}
    end

    test "the client is told that Kaiya's last spell goes off before she is taken away, won or lost", %{id: id, zone: zone} do
      scale_time(0.2)
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      [east, south, _west] = @stones
      winner = at_the_stone(zone, id, east, listener(:winner))
      use_stone(zone, winner, east)
      stop_clock(zone, 3_000)
      [%{entity: %{guid: kaiya}}] = eventually(fn -> one_kaiya(zone, east) end, @patience)
      for _ <- 1..2, do: kill(zone, bonerazers(zone, east), winner)
      assert goes_off_first(:winner, kaiya, @level_up_and_leave)

      loser = at_the_stone(zone, id + 1, south, listener(:loser))
      use_stone(zone, loser, south)
      [%{entity: %{guid: kaiya}}] = eventually(fn -> one_kaiya(zone, south) end, @patience)
      assert {:ok, :killed} = Instance.death_admin(zone, loser, :kill)
      assert goes_off_first(:loser, kaiya, @leave)
    end

    test "a script reload during the fight takes Kaiya away at once", %{id: id, zone: zone} do
      scale_time(0.2)
      [east | _] = @stones
      guid = at_the_stone(zone, id, east)
      use_stone(zone, guid, east)
      bonerazers(zone, east)
      assert one_kaiya(zone, east)
      send(GenServer.whereis(via(zone)), :scripts_reloaded)
      assert eventually(fn -> kaiyas(zone, east) == [] end, @patience)
      refute going_later?(zone, east)
    end

    test "a lost one whose record has no spell for it takes Kaiya away at once", %{id: id, zone: zone} do
      scale_time(0.2)
      change_records(fn h -> %{h | leavers: for(l <- h.leavers, do: put_in(l.casts.lost, nil))} end)
      [east | _] = @stones
      guid = at_the_stone(zone, id, east)
      use_stone(zone, guid, east)
      bonerazers(zone, east)
      assert one_kaiya(zone, east)
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert eventually(fn -> kaiyas(zone, east) == [] end, @patience)
      refute going_later?(zone, east)
    end

    test "nobody can hurt Kaiya, she binds the stone, and a use during the fight leaves her there", %{id: id, zone: zone} do
      scale_time(0.2)
      [{_, creature, _, _, _} = east | _] = @stones
      guid = at_the_stone(zone, id, east)
      hold_check(zone)
      use = [%{guid: guid}, %{creature_id: creature}, :activate]
      spawns = fn -> Enum.count(actions(zone), &match?({_, {:spawn, @kaiya, _, _}}, &1)) end

      trigger(zone, "QuestHoldouts", :on_activate, use)
      stop_clock(zone, 3_000)
      bonerazers(zone, east)
      assert spawns.() == 1
      [%{entity: %{guid: kaiya}} = unit] = kaiyas(zone, east)
      assert %{passive: true, invulnerable: true} = unit.script_flags
      casts = GenServer.call(via(zone), :get_state).creature_casters[kaiya].pending
      assert [@binding] = for({_, cast} <- casts, do: cast.spell4.id)

      trigger(zone, "QuestHoldouts", :on_activate, use)
      assert spawns.() == 1
      assert [%{entity: %{guid: ^kaiya}}] = kaiyas(zone, east)
    end

    test "the attackers shout as they come, die and kill a player: each its own lines", %{id: id, zone: zone} do
      scale_time(0.2)
      always_cry(100)
      [east | _] = @stones
      guid = at_the_stone(zone, id, east, listener(:player))
      use_stone(zone, guid, east)
      stop_clock(zone, 3_000)

      for {last, wave} <- [{@huntress, 1}, {@helmstriker, 2}] do
        units = bonerazers(zone, east)
        came = fn -> {cries(:player, :fight, @invader), cries(:player, :fight, @huntress)} end
        # (a Helmstriker has the Invaders' lines)
        expected = if last == @huntress, do: {2, 1}, else: {5, 1}
        assert eventually(fn -> came.() == expected end, @patience), "wave #{wave}: #{inspect(came.())}"

        if wave == 1 do
          kill(zone, units, guid)
          died = fn -> {cries(:player, :death, @invader), cries(:player, :death, @huntress)} end
          assert eventually(fn -> died.() == {2, 1} end, @patience), inspect(died.())
        end
      end

      assert cries(:player, :kill, @invader) == 0
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1})
      assert eventually(fn -> cries(:player, :kill, @invader) == 1 end, @patience)
      assert script_errors(zone) == []
    end

    test "attackers whose chance is 0 say nothing", %{id: id, zone: zone} do
      scale_time(0.2)
      always_cry(0)
      [{_, _, _, lines, _} = east | _] = @stones
      guid = at_the_stone(zone, id, east, listener(:player))
      use_stone(zone, guid, east)
      stop_clock(zone, 3_000)
      kill(zone, bonerazers(zone, east), guid)
      units = bonerazers(zone, east)
      # (the victory cuts off a line that is still to come)
      assert eventually(fn -> Enum.at(lines, 2) in bubbles(:player) end, @patience)
      kill(zone, units, guid)
      # (Kaiya's last line comes after all of theirs would)
      assert eventually(fn -> List.last(lines) in bubbles(:player) end, @patience)
      assert Enum.sort(bubbles(:player)) == Enum.sort(lines)
    end

    test "at two stones at once each Kaiya says her own lines", %{id: id, zone: zone} do
      scale_time(0.2)
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      [east, _south, west] = @stones
      first = at_the_stone(zone, id, east)
      second = at_the_stone(zone, id + 1, west)
      use_stone(zone, first, east)
      use_stone(zone, second, west)

      for {_, _, _, [start, wave | _], _} = stone <- [east, west] do
        assert eventually(fn -> kaiyas(zone, stone) != [] end, @patience)
        [%{entity: %{guid: kaiya}}] = kaiyas(zone, stone)
        assert eventually(fn -> Enum.take(said_by(zone, kaiya), 2) == [start, wave] end, @patience)
      end
    end

    test "only the recorded steps wait for a holdout: another step to use a unit is done by the use" do
      {:ok, info} = Info.get(@sanctuary)

      for {step, stone, _, _, index} <- @stones do
        o = Enum.at(info.objectives, index)
        assert o.id == step
        refute ObjectiveRules.matches?(o, {:activate, stone}, MapSet.new())
        assert ObjectiveRules.matches?(%{o | id: 0}, {:activate, stone}, MapSet.new())
      end
    end
  end

  # (no zone: this world takes long to load on a busy machine)
  describe "In Too Deep, the records" do
    test "the attackers come from the north-west, the south-west, and the last two from the north on both sides" do
      h = QuestHoldouts.get(@pod_step)

      assert sides(h) == [
               List.duplicate({:north, :west}, 3),
               List.duplicate({:south, :west}, 4),
               [{:north, :west}, {:north, :east}]
             ]

      assert Holdout.initial_delay_ms(h) == 2_500
      assert Holdout.clear_pause_ms(h) == 8_800
    end

    test "Samantha's run takes as long as the last step took in the recording, 12.6 s" do
      [%{at: at, path: path, speed: speed, leave_ms: leave_ms}] = QuestHoldouts.get(@pod_step).leavers
      way = [at | path] |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> distance(a, b) end) |> Enum.sum()
      assert_in_delta leave_ms / 1_000 + way / speed, 12.6, 0.5
    end

    test "it is the Exile quest's defence at its own pod" do
      exile = QuestHoldouts.get(@pod_step)
      dominion = QuestHoldouts.get(@dominion_pod_step)

      same = [:type, :initial_spawn_time, :max_time_between_waves, :max_event_time, :clear_pause_ms, :ring, :world]
      assert Map.take(dominion, same) == Map.take(exile, same)
      assert Enum.map(dominion.waves, & &1.spawns) == Enum.map(exile.waves, & &1.spawns)
      assert sides(dominion) == sides(exile)
      assert dominion.provenance == "guess"
    end
  end

  describe "In Too Deep" do
    @describetag timeout: 180_000
    @describetag world: 1061

    setup :zone

    # Report of #3022: with the pod unlocked, its marker did the defence, and no enemy came.
    test "coming to the pod neither does the defence nor starts it; unlocking the pod does, and three waves come",
         %{id: id, zone: zone} do
      scale_time(0.2)
      {x, y, z} = pod()
      guid = at_the_pod(zone, id, [0, 0, 0], connection(), {x + 40.0, y, z})
      Instance.player_moved(zone, guid, pod(), nil)
      Process.sleep(2_500)
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert objectives(id, @too_deep) == [0, 0, 0]

      hold_check(zone)
      unlock(zone, guid)
      stop_clock(zone, 3_000)
      assert %{event: 451, mode: 2} = status(await_packet(:server_path_soldier_holdout_status, @patience))
      assert eventually(fn -> objectives(id, @too_deep) == [1, 0, 0] end, @patience)

      # (a marker is looked at when the player moves, and its step is open from here on)
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)

      for {wave, expected} <- [
            {0, %{@peep => 2, @slitherer => 1}},
            {1, %{@peep => 2, @slitherer => 2}},
            {2, %{@corruptor => 2}}
          ] do
        assert next_wave() == {451, wave}
        units = grimvault(zone, expected |> Map.values() |> Enum.sum())
        assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected
        assert objectives(id, @too_deep) == [1, 0, 0]
        kill(zone, units, guid)
      end

      assert ending() == {451, @success}
      assert eventually(fn -> Enum.at(objectives(id, @too_deep), 1) == 1 end, @patience)

      # (in the recording it stands there open afterwards)
      [pod] = creatures_of(zone, @pod, pod(), 5.0)
      refute pod.entity.guid in Instance.hidden_units(zone, guid)
      assert script_errors(zone) == []
    end

    test "Samantha cries out from the pod with each wave, over it and not in the chat", %{id: id, zone: zone} do
      scale_time(0.2)
      guid = at_the_pod(zone, id, [0, 0, 0])
      unlock(zone, guid)
      stop_clock(zone, 3_000)

      for {count, text} <- [{3, 449_014}, {4, 449_018}, {2, 449_046}] do
        units = grimvault(zone, count)
        assert_action(zone, {:say, {:creature_id, @pod}, {:line, ^text}}, @patience)
        kill(zone, units, guid)
      end
    end

    # In the recording "Chase the stowaway" is done 12.6 s after the step before it, with the player still near the pod.
    # That it is her arrival that does it is our reading.
    test "after the victory Samantha runs from the pod to where she takes the quest in, which does the last step",
         %{id: id, zone: zone} do
      scale_time(0.2)
      [samantha] = QuestHoldouts.get(@pod_step).leavers
      guid = at_the_pod(zone, id, [0, 0, 0], listener(:winner))
      on_exit(fn -> MemoryStore.reset(id + 1) end)

      hardy(zone, listener(:bystander),
        id: id + 1,
        position: pod(),
        character: [level: 46],
        health: 5_000_000
      )

      unlock(zone, guid)
      stop_clock(zone, 3_000)
      for count <- [3, 4, 2], do: kill(zone, grimvault(zone, count), guid)

      assert eventually(fn -> objectives(id, @too_deep) == [1, 1, 0] end, @patience)
      at = samantha.at
      assert_action(zone, {:spawn, @samantha, ^at, _}, @patience)
      # (from the script's log: she is off again at once)
      assert [guid] == for({_, {:spawn, @samantha, ^at, opts}} <- actions(zone), do: opts.only_for)
      assert eventually(fn -> 448_721 in bubbles(:winner) end, @patience)

      # (at the end of her way she is where the quest's receiver stands, who is there for everybody)
      [receiver] = creatures_of(zone, @samantha, List.last(samantha.path), 3.0)
      assert receiver.spawn_def[:only_for] == nil

      assert eventually(fn -> objectives(id, @too_deep) == [1, 1, 1] end, @patience)
      # (her last leg takes 1.2 s)
      assert step_after_last_leg(zone, samantha) >= 1_000
      assert eventually(fn -> length(creatures_of(zone, @samantha, pod(), 200.0)) == 1 end, @patience)

      refute 448_721 in bubbles(:bystander)
      assert Enum.count(bubbles(:winner), &(&1 == 448_721)) == 1
      assert script_errors(zone) == []
    end

    test "who was away when she got there does the last step by talking to her", %{id: id, zone: zone} do
      %{path: path} = hd(QuestHoldouts.get(@pod_step).leavers)
      place = List.last(path)
      guid = at_the_pod(zone, id, [1, 1, 0], connection(), place)
      [samantha] = creatures_of(zone, @samantha, place, 3.0)
      Instance.entity_interact(zone, guid, samantha.entity.guid)
      assert eventually(fn -> objectives(id, @too_deep) == [1, 1, 1] end, @patience)
    end

    test "a lost one starts again at the pod for who has unlocked it", %{id: id, zone: zone} do
      scale_time(0.05)
      guid = at_the_pod(zone, id, [1, 0, 0])
      stop_clock(zone)
      assert next_wave() == {451, 0}
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {451, @fail_death}
      assert objectives(id, @too_deep) == [1, 0, 0]
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      assert next_wave() == {451, 0}
    end
  end

  describe "In Too Deep, Dominion" do
    @describetag timeout: 180_000
    @describetag world: 1061

    setup :zone

    test "unlocking the pod starts it; after three waves Tinia runs to where she takes the quest in, which does the last step",
         %{id: id, zone: zone} do
      scale_time(0.2)
      %{position: place, leavers: [tinia]} = QuestHoldouts.get(@dominion_pod_step)
      save(id, @dominion_deep, 1, [0, 0, 0])

      guid =
        hardy(zone, listener(:winner),
          id: id,
          position: place,
          character: [level: 46, faction_id: 166, race: 1],
          health: 5_000_000
        )

      [pod] = creatures_of(zone, @dominion_pod, place, 5.0)
      Instance.activate_unit(zone, guid, pod.entity.guid)
      stop_clock(zone, 3_000)
      for count <- [3, 4, 2], do: kill(zone, grimvault(zone, count, place), guid)

      assert eventually(fn -> objectives(id, @dominion_deep) == [1, 1, 0] end, @patience)
      assert eventually(fn -> 362_365 in bubbles(:winner) end, @patience)
      [receiver] = creatures_of(zone, @tinia, List.last(tinia.path), 3.0)
      assert receiver.spawn_def[:only_for] == nil
      assert eventually(fn -> objectives(id, @dominion_deep) == [1, 1, 1] end, @patience)
      # (her last leg takes 3.4 s)
      assert step_after_last_leg(zone, tinia) >= 3_000
      assert eventually(fn -> length(creatures_of(zone, @tinia, place, 200.0)) == 1 end, @patience)
      assert script_errors(zone) == []
    end

    test "who was away when she got there does the last step by talking to her", %{id: id, zone: zone} do
      %{leavers: [%{path: path}]} = QuestHoldouts.get(@dominion_pod_step)
      place = List.last(path)
      save(id, @dominion_deep, 1, [1, 1, 0])

      guid =
        hardy(zone, connection(),
          id: id,
          position: place,
          character: [level: 46, faction_id: 166, race: 1],
          health: 5_000_000
        )

      [tinia] = creatures_of(zone, @tinia, place, 3.0)
      Instance.entity_interact(zone, guid, tinia.entity.guid)
      assert eventually(fn -> objectives(id, @dominion_deep) == [1, 1, 1] end, @patience)
    end
  end

  # The recording (Kirsti, part 114, from 28:37 and from 31:57). Its marker did the step for who came up to him, and
  # nobody attacked (reports 840, 2608 and 3095).
  describe "Rescuing the Chief Mineralogist" do
    @describetag world: 1061
    setup :zone

    test "coming up to him neither does the step nor starts it; talking to him does, and five waves come",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = at_the_mineralogist(zone, id)
      Process.sleep(2_500)
      refute_received {:sent, :server_path_soldier_holdout_status, _, _}
      assert objectives(id, @saving) == [1, 1, 0, 0]

      talk_to_the_mineralogist(zone, guid)
      stop_clock(zone, 3_000)

      assert %{event: 367, mode: 2, wave: 0xFFFFFFFF} =
               status(await_packet(:server_path_soldier_holdout_status, @patience))

      for {wave, expected} <- @sandthorne do
        assert next_wave() == {367, wave}
        units = sandthorne(zone, expected)
        assert objectives(id, @saving) == [1, 1, 0, 0]
        kill(zone, units, guid)
      end

      assert ending() == {367, @success}
      assert eventually(fn -> Enum.at(objectives(id, @saving), 2) == 1 end, @patience)
      assert script_errors(zone) == []
    end

    test "the first wave comes 5 s after the start, each next one 5 s after the last one is dead" do
      h = QuestHoldouts.get(@saving_step)
      assert Holdout.initial_delay_ms(h) == 5_000
      assert Holdout.clear_pause_ms(h) == 5_000
      assert Holdout.max_time_ms(h) == 180_000
    end

    test "saved, he thanks the player and runs off, which does the last step; then he is back for the next one",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      %{escape: %{path: path}} = QuestHoldouts.get(@saving_step)
      guid = at_the_mineralogist(zone, id)
      [%{spawn_position: home}] = creatures_of(zone, @mineralogist, ledge(), 5.0)
      talk_to_the_mineralogist(zone, guid)
      stop_clock(zone, 3_000)
      for {_, expected} <- @sandthorne, do: kill(zone, sandthorne(zone, expected), guid)
      assert ending() == {367, @success}

      # Somebody else on the step cannot start it with him while he is on his way.
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      other = at_the_mineralogist(zone, id + 1)
      Instance.activate_unit(zone, other, mineralogist(zone).entity.guid)
      assert_action(zone, {:say, {:creature_id, @mineralogist}, {:text_id, 538_882}}, @patience)
      assert_action(zone, {:move_path, {:creature_id, @mineralogist}, ^path, _}, @patience)
      assert script(zone, "PathHoldout") == nil
      assert objectives(id, @saving) == [1, 1, 1, 0]

      # (the quest is done, for who won alone)
      assert eventually(fn -> objectives(id, @saving) == [1, 1, 1, 1] end, @patience)
      assert objectives(id + 1, @saving) == [1, 1, 0, 0]

      assert eventually(
               fn -> distance(place_of_the_mineralogist(zone), home) < 0.5 end,
               @patience
             )

      talk_to_the_mineralogist(zone, other)
      assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
      assert script_errors(zone) == []
    end

    test "away from his ledge when the script is loaded anew, he goes back to it", %{zone: zone} do
      %{escape: %{path: path}} = QuestHoldouts.get(@saving_step)

      [%{entity: %{guid: chief}, spawn_position: home}] =
        creatures_of(zone, @mineralogist, ledge(), 5.0)

      # The end of his way, where the script that would have sent him home was unloaded.
      :ok =
        Instance.update_creature(
          zone,
          chief,
          &Map.put(%{&1 | entity: %{&1.entity | position: List.last(path)}}, :move, nil)
        )

      assert distance(place_of_the_mineralogist(zone), home) > 40.0

      trigger(zone, "QuestHoldouts", :on_load, [])

      assert eventually(
               fn -> distance(place_of_the_mineralogist(zone), home) < 0.5 end,
               @patience
             )

      assert script_errors(zone) == []
    end

    test "he calls for help, and says a line as each wave comes; a lost one starts when he is talked to again",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.2)
      guid = at_the_mineralogist(zone, id)

      for text <- [393_703, 393_707],
          do:
            assert_action(zone, {:say, {:creature_id, @mineralogist}, {:line, ^text}}, @patience)

      talk_to_the_mineralogist(zone, guid)
      assert next_wave() == {367, 0}
      assert_action(zone, {:say, {:creature_id, @mineralogist}, {:text_id, 329_272}}, @patience)
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {367, @fail_death}
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)

      # (longer than the pause after which one that a step of its own started would begin again)
      Process.sleep(5_000)
      assert script(zone, "PathHoldout") == nil
      talk_to_the_mineralogist(zone, guid)
      assert next_wave() == {367, 0}
      assert objectives(id, @saving) == [1, 1, 0, 0]
      assert script_errors(zone) == []
    end

    test "a player who comes while it is on takes part, and both have saved him", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = at_the_mineralogist(zone, id)
      talk_to_the_mineralogist(zone, guid)
      stop_clock(zone, 3_000)
      assert next_wave() == {367, 0}

      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      test = self()
      relay = spawn_link(fn -> relay(test) end)
      at_the_mineralogist(zone, other, connection(relay))
      assert_receive {:other, {:sent, :server_path_soldier_holdout_status, _, _}}, @patience

      for {_, expected} <- @sandthorne, do: kill(zone, sandthorne(zone, expected), guid)

      for player <- [id, other],
          do: assert(eventually(fn -> objectives(player, @saving) == [1, 1, 1, 1] end, @patience))

      assert script_errors(zone) == []
    end

    test "who goes away has lost it, and nothing is in the way of the next one", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      guid = at_the_mineralogist(zone, id)
      [%{spawn_position: home}] = creatures_of(zone, @mineralogist, ledge(), 5.0)
      talk_to_the_mineralogist(zone, guid)
      assert next_wave() == {367, 0}
      {_, first_wave} = hd(@sandthorne)
      _ = sandthorne(zone, first_wave)

      {x, y, z} = ledge()
      Instance.player_moved(zone, guid, {x - 200.0, y, z}, nil)
      assert ending() == {367, @fail_leave}
      assert objectives(id, @saving) == [1, 1, 0, 0]

      # (he never left his place, and the attackers go with the run)
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, 5_000)
      assert distance(place_of_the_mineralogist(zone), home) < 0.5

      left = fn ->
        for creature <- Map.keys(first_wave),
            c <- creatures_of(zone, creature, ledge(), 30.0),
            c.entity.health > 0,
            do: creature
      end

      assert eventually(fn -> left.() == [] end, @patience)

      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      test = self()
      relay = spawn_link(fn -> relay(test) end)
      second = at_the_mineralogist(zone, other, connection(relay))
      talk_to_the_mineralogist(zone, second)
      assert_receive {:other, {:sent, :server_path_soldier_hold_out_next_wave, _, _}}, @patience
      _ = sandthorne(zone, first_wave)
      assert script_errors(zone) == []
    end
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp ledge, do: QuestHoldouts.get(@saving_step).position

  defp at_the_mineralogist(zone, id, conn \\ connection()) do
    save(id, @saving, 1, [1, 1, 0, 0])

    hardy(zone, conn,
      id: id,
      position: ledge(),
      character: [level: 45, faction_id: 166],
      health: 50_000_000
    )
  end

  defp mineralogist(zone) do
    [unit] = creatures_of(zone, @mineralogist, ledge(), 100.0)
    unit
  end

  defp talk_to_the_mineralogist(zone, guid),
    do: Instance.activate_unit(zone, guid, mineralogist(zone).entity.guid)

  # Where he is now, on his way too.
  defp place_of_the_mineralogist(zone),
    do: CreatureCombat.current_position(mineralogist(zone), System.monotonic_time(:millisecond))

  # The living attackers of a wave (`%{creature => count}`), once they are all there. (Others of the camp stand from
  # 50 m on.)
  defp sandthorne(zone, expected) do
    here = fn ->
      for id <- Map.keys(expected),
          c <- creatures_of(zone, id, ledge(), 30.0),
          c.entity.health > 0,
          do: c
    end

    count = fn -> Enum.frequencies_by(here.(), & &1.entity.creature_id) end
    assert eventually(fn -> count.() == expected end, @patience), inspect(count.())
    here.()
  end

  # A player of the quest's own faction on the first step of a quest of Wilderrun, at its marker, or as far east of it as
  # told.
  defp at_the_datachron(zone, id, step, progress, conn, off \\ 0.0) do
    %{position: {x, y, z}} = h = QuestHoldouts.get(step)
    save(id, h.quest_id, 1, progress)
    faction = if step == @pinned_step, do: 166, else: 167

    hardy(zone, conn,
      id: id,
      position: {x + off, y, z},
      character: [level: 38, faction_id: faction],
      health: 5_000_000
    )
  end

  # A step's plan changed for one test.
  defp change_plan(step, change) do
    plan = change.(QuestHoldouts.get(step))
    key = {QuestHoldouts, :index}
    index = :persistent_term.get(key)
    on_exit(fn -> :persistent_term.put(key, index) end)

    :persistent_term.put(key, %{
      index
      | all: [plan | Enum.reject(index.all, &(&1.objective_id == step))],
        by_objective: Map.put(index.by_objective, step, plan)
    })

    plan
  end

  # Neither fights nor can be hurt (a rival is of the other faction).
  defp harmless?(copy), do: match?(%{script_flags: %{passive: true, invulnerable: true}}, copy)

  defp use_datachron(zone, guid, datachron, step) do
    [unit] = creatures_of(zone, datachron, QuestHoldouts.get(step).position, 5.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  # The living attackers of a holdout, once all `count` are there.
  defp assailants(zone, step, count) do
    %{position: at} = h = QuestHoldouts.get(step)
    ids = for(%{spawns: spawns} <- h.waves, {creature, _} <- spawns, uniq: true, do: creature)

    mine = fn ->
      for c <- alive(zone, ids, at), c.spawn_def[:respawn_time_ms] in [nil, 0], do: c
    end

    assert eventually(fn -> length(mine.()) == count end, @patience),
           "#{length(mine.())} of #{count}"

    mine.()
  end

  # The unit of a creature that was spawned for the player alone.
  defp own_copy(zone, creature, guid, place),
    do: Enum.find(creatures_of(zone, creature, place, 200.0), &(&1.spawn_def[:only_for] == guid))

  # Is the unit kept from the player's view by its gate?
  defp unseen?({world, instance}, guid, unit) do
    state = GenServer.call(Instance.via_tuple(world, instance), :get_state)
    Instance.unseen?(state.player_info[guid], unit)
  end

  # What those of `guids` shouted of the trial's texts for a moment (`cries`): `{guid, text}`, in order.
  defp shouts(zone, guids, on) do
    texts = for %{on: ^on} = c <- QuestHoldouts.get(@trial_step).cries, t <- c.text_ids, do: t
    for {_, {:say, guid, {:line, text}}} <- actions(zone), guid in guids, text in texts, do: {guid, text}
  end

  # The trial's plan changed for one test.
  defp change_trial(change) do
    plan = change.(QuestHoldouts.get(@trial_step))
    key = {QuestHoldouts, :index}
    index = :persistent_term.get(key)
    on_exit(fn -> :persistent_term.put(key, index) end)

    :persistent_term.put(key, %{
      index
      | all: [plan | Enum.reject(index.all, &(&1.objective_id == @trial_step))],
        by_objective: Map.put(index.by_objective, @trial_step, plan)
    })

    plan
  end

  defp territory, do: QuestHoldouts.get(@territory_step).position

  defp at_the_walker(zone, id, conn \\ connection()) do
    save(id, @territory, 1, [0])
    MemoryStore.save_quest(id, %{id: 6588, state: 3, flags: 0, objectives: [], reset: nil})
    hardy(zone, conn, id: id, position: territory(), character: [level: 7, faction_id: 166], health: 5_000_000)
  end

  defp examine(zone, guid) do
    [walker] = creatures_of(zone, @walker, territory(), 1.0)
    Instance.activate_unit(zone, guid, walker.entity.guid)
  end

  # The use of the spirit-walker without the 2 s of its cast: it has happened when the zone answers next.
  defp examine_at_once(zone, guid) do
    [walker] = creatures_of(zone, @walker, territory(), 1.0)
    Instance.activate_unit(zone, guid, walker.entity.guid, :plain)
  end

  # Kills the four waves; `before_last` runs before the last of them dies.
  defp win(zone, guid, before_last \\ fn -> :ok end) do
    for count <- [2, 2, 2], do: kill(zone, stormseekers(zone, count), guid)
    units = stormseekers(zone, 3)
    before_last.()
    kill(zone, units, guid)
  end

  # The living attackers, once all `count` are there.
  defp stormseekers(zone, count) do
    ids = [@hydroguard, @mist_dancer, @wave_caller]
    assert eventually(fn -> length(alive(zone, ids, territory())) == count end, @patience)
    alive(zone, ids, territory())
  end

  # Two players on "Defend the Gate": one beside Kit, 33 m from the marker, and a Stalker at the marker, who starts it.
  # Tag only the end packet, after the ordinary connection has checked it with the client.
  defp ending_connection(who) do
    test = self()
    connection(spawn_link(fn -> forward_ending(test, who) end))
  end

  defp forward_ending(test, who) do
    receive do
      {:sent, :server_path_soldier_holdout_end, data, verdict} ->
        send(test, {:sent, :server_path_soldier_holdout_end, {who, data}, verdict})

      message ->
        send(test, message)
    end

    forward_ending(test, who)
  end

  defp two_on_the_step(zone, id), do: two_on_the_step(zone, id, {connection(), connection()})

  defp two_on_the_step(zone, id, {first, second}) do
    other = id + 1
    on_exit(fn -> MemoryStore.reset(other) end)
    for i <- [id, other], do: save(i, @gate, 1, [0])

    guid =
      hardy(zone, first, id: id, position: @kit, character: [level: 14], health: 5_000_000)

    marker = QuestHoldouts.get(@gate_step).position
    stalker = [level: 14, class: 5]

    {guid,
     hardy(zone, second, id: other, position: marker, character: stalker, health: 5_000_000)}
  end

  # `ScriptCase.enter/3`'s `health:` gives way to the character's own on entry (2,800 at level 14), and a player who
  # stands in a wave dies in about 16 s: the zone is given the health after the entry.
  defp hardy(zone, conn, opts) do
    guid = enter(zone, conn, opts)
    health = Keyword.fetch!(opts, :health)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    guid
  end

  defp targets(units), do: for(c <- units, uniq: true, do: c.ai.target_guid)

  # The `:wave` timer the run armed last (ms).
  defp last_wave_timer(zone),
    do: List.last(for({"PathHoldout", {:timer, :wave, ms}} <- actions(zone), do: ms))

  defp aggro_immune?({world, instance}, guid) do
    state = GenServer.call(Instance.via_tuple(world, instance), :get_state)
    BezgelorWorld.Zone.PlayerAuras.aggro_immune?(state.player_info[guid])
  end

  # Whether the player is immune to aggro, and the targets of the Gate's living attackers, from one
  # look at the zone.
  defp immune_and_targets({world, instance}, guid) do
    state = GenServer.call(Instance.via_tuple(world, instance), :get_state)
    marker = QuestHoldouts.get(@gate_step).position

    targets =
      for c <- Map.values(state.zone_creatures.creatures),
          c.entity.creature_id in [@soldier, @cadet],
          c.entity.health > 0,
          distance(c.entity.position, marker) < 70.0,
          uniq: true,
          do: c.ai.target_guid

    {BezgelorWorld.Zone.PlayerAuras.aggro_immune?(state.player_info[guid]), targets}
  end

  defp pod, do: QuestHoldouts.get(@pod_step).position

  # The side of the place each attacker of each wave comes from (x grows to the east, z to the south).
  defp sides(%{waves: waves, position: {px, _, pz}}) do
    for %{from: from} <- waves do
      for {x, z} <- from, do: {if(z < pz, do: :north, else: :south), if(x < px, do: :west, else: :east)}
    end
  end

  # How long after who leaves set off on the last leg their step was done (ms), from the script's log. Done once.
  defp step_after_last_leg(zone, %{step: step, path: path}) do
    last = List.last(path)
    log = Instance.scripts(zone, :log)
    assert [done] = for(%{action: {:advance_objective, _, ^step, 1}, at: at} <- log, do: at)
    assert [set_off] = for(%{action: {:move_to, {:spawned, _}, ^last, _}, at: at} <- log, do: at)
    done - set_off
  end

  defp at_the_pod(zone, id, progress, conn \\ connection(), position \\ nil) do
    save(id, @too_deep, 1, progress)
    hardy(zone, conn, id: id, position: position || pod(), character: [level: 46], health: 5_000_000)
  end

  defp unlock(zone, guid) do
    [unit] = creatures_of(zone, @pod, pod(), 5.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  # The living attackers at the pod, once all `count` are there.
  defp grimvault(zone, count, place \\ nil) do
    ids = [@peep, @slitherer, @corruptor]
    place = place || pod()

    assert eventually(fn -> length(alive(zone, ids, place)) == count end, @patience),
           "#{length(alive(zone, ids, place))} of #{count}"

    alive(zone, ids, place)
  end

  defp pool, do: QuestHoldouts.get(@pool_step).position

  defp flag_place, do: QuestHoldouts.get(@morale_step).position

  # Each red standard of the four steps before the flag, with the blue one on its spot.
  defp standards(zone) do
    for {red_id, blue_id} <- @standards,
        red <- zone |> creatures_of(red_id, flag_place()) |> Enum.sort_by(& &1.entity.guid) do
      assert [blue] = creatures_of(zone, blue_id, red.spawn_position, 0.1)
      {red, blue}
    end
  end

  # Of these pairs the player sees the red one alone, or the blue one alone.
  defp assert_shown(zone, guid, shown) do
    red = for {red, blue} <- Keyword.get(shown, :red, []), do: {red.entity.guid, blue.entity.guid}

    blue =
      for {red, blue} <- Keyword.get(shown, :blue, []), do: {blue.entity.guid, red.entity.guid}

    assert eventually(
             fn ->
               hidden = Instance.hidden_units(zone, guid)

               Enum.all?(red ++ blue, fn {seen, not_seen} ->
                 seen not in hidden and not_seen in hidden
               end)
             end,
             @patience
           )
  end

  # A player of "Striking Morale" whose four banners are swapped.
  # (`flag_step`: the progress of the flag's own step)
  defp at_the_flag(zone, id, position, flag_step \\ 0) do
    {:ok, info} = Info.get(@morale)
    swapped = for o <- Enum.take(info.objectives, 4), do: Info.max_progress(o)
    progress = swapped ++ [flag_step, 0]

    save(id, @morale, 1, progress)

    hardy(zone, connection(),
      id: id,
      position: position,
      character: [level: 18],
      health: 5_000_000
    )
  end

  # A Dominion player of "Terminated!" at the Eldan Power Controller, which they have not used.
  defp in_broodlab(zone, id) do
    save(id, @terminated, 1, [0, 0, 0])

    hardy(zone, connection(),
      id: id,
      position: QuestHoldouts.get(@terminated_step).position,
      character: [level: 9, faction_id: 166],
      health: 5_000_000
    )
  end

  defp console(zone, creature) do
    [unit] = creatures_of(zone, creature, QuestHoldouts.get(@terminated_step).position, 60.0)
    unit
  end

  # The four Pests of a wave, once all are there.
  defp pests(zone) do
    at = QuestHoldouts.get(@terminated_step).position
    assert eventually(fn -> length(alive(zone, [@pest], at)) == 4 end, @patience)
    alive(zone, [@pest], at)
  end

  # The living attackers of the flag, once all `count` are there.
  defp morale_units(zone, count) do
    ids = [@conscript, @ensign, @cavalier, @heavy_ensign]

    assert eventually(fn -> length(alive(zone, ids, flag_place())) == count end, @patience),
           "#{length(alive(zone, ids, flag_place()))} of #{count}"

    alive(zone, ids, flag_place())
  end

  defp at_the_pool(zone, id, progress, conn \\ connection(), position \\ nil) do
    save(id, @pool, 1, progress)

    MemoryStore.save_quest(id, %{id: @before_pool, state: 3, flags: 0, objectives: [], reset: nil})

    hardy(zone, conn,
      id: id,
      position: position || pool(),
      character: [level: 12],
      health: 5_000_000
    )
  end

  # A connection whose packets come to the test as `{name, opcode, data}`, as they are sent (not by way of the client's
  # parser, as `connection/0` sends them).
  defp listener(name) do
    test = self()
    spawn_link(fn -> listen(test, name) end)
  end

  defp listen(test, name) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {name, opcode, data})
      _ -> :ok
    end

    listen(test, name)
  end

  # What a listener has been sent so far, and the texts of the bubbles among it.
  defp packets(name, opcode) do
    {:messages, messages} = Process.info(self(), :messages)
    for {^name, ^opcode, data} <- messages, do: data
  end

  defp bubbles(name) do
    for data <- packets(name, :server_story_text_unit) do
      {:ok, text_id, _} = PacketReader.read_bits(PacketReader.new(data), 32)
      text_id
    end
  end

  # The texts of the chat lines a listener has been sent (ServerChat: channel, chat id, three flags, realm, sender, its
  # name and realm, presence, text).
  defp chat_texts(name) do
    for data <- packets(name, :server_chat) do
      r = PacketReader.new(data)
      {:ok, _, r} = PacketReader.read_bits(r, 14 + 64 + 3 + 14 + 64)
      {:ok, _, r} = PacketReader.read_wide_string(r)
      {:ok, _, r} = PacketReader.read_wide_string(r)
      {:ok, _, r} = PacketReader.read_bits(r, 3)
      {:ok, text, _} = PacketReader.read_wide_string(r)
      text
    end
  end

  defp text(text_id) do
    {:ok, text} = BezgelorData.get_text(text_id)
    text
  end

  # A turn of the creature to a point that faces the yaw from `from`.
  defp faces?({_, {:face, {:creature_id, creature}, {x, _, z}}}, creature, {fx, _, fz}, yaw),
    do: abs(:math.atan2(-(x - fx), -(z - fz)) - yaw) < 1.0e-6

  defp faces?(_action, _creature, _from, _yaw), do: false

  # A player of "Sanctuary Enshrined" at a stone's holdout, who has spoken with Kaiya.
  defp at_the_stone(zone, id, {step, _, _, _, _}, conn \\ connection()) do
    save(id, @sanctuary, 1, [1, 0, 0, 0])
    at = QuestHoldouts.get(step).position
    hardy(zone, conn, id: id, position: at, character: [level: 7], health: 5_000_000)
  end

  defp use_stone(zone, guid, {step, creature, _, _, _}) do
    [unit] = creatures_of(zone, creature, QuestHoldouts.get(step).position, 40.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  # The living attackers at a stone, once all three are there.
  defp bonerazers(zone, {step, _, _, _, _}) do
    ids = [@invader, @huntress, @helmstriker]
    at = QuestHoldouts.get(step).position
    assert eventually(fn -> length(alive(zone, ids, at)) == 3 end, @patience), "#{length(alive(zone, ids, at))} of 3"
    alive(zone, ids, at)
  end

  defp kaiyas(zone, {step, _, _, _, _}), do: creatures_of(zone, @kaiya, QuestHoldouts.get(step).position, 10.0)

  defp one_kaiya(zone, stone), do: with([] <- kaiyas(zone, stone), do: nil)

  # Was the listener sent the ServerSpellGo of the unit's cast of the spell, and only then its ServerEntityDestroy?
  defp goes_off_first(name, unit, spell) do
    gone = fn data -> match?({:ok, ^unit, _}, PacketReader.read_uint32(PacketReader.new(data))) end
    assert eventually(fn -> Enum.any?(packets(name, :server_entity_destroy), gone) end, @patience)
    {:messages, messages} = Process.info(self(), :messages)

    casts =
      for {^name, :server_spell_start, data} <- messages,
          %{spell4_id: ^spell, caster_id: ^unit, server_unique_id: cast} <- [SpellPacketDecode.start(data)],
          do: cast

    went = Enum.find_index(messages, &(match?({^name, :server_spell_go, _}, &1) and SpellPacketDecode.go(elem(&1, 2)).server_unique_id in casts))
    left = Enum.find_index(messages, &(match?({^name, :server_entity_destroy, _}, &1) and gone.(elem(&1, 2))))
    went != nil and went < left
  end

  # Every attacker shouts with this chance (in percent), from the next run on.
  defp always_cry(chance),
    do: change_records(fn h -> %{h | cries: for(c <- h.cries, do: %{c | chance: chance})} end)

  # Was a timer set for Kaiya to go after a while?
  defp going_later?(zone, {step, _, _, _, _}),
    do: Enum.any?(actions(zone), &match?({_, {:timer, {:leaver, ^step, @kaiya, _}, _, _}}, &1))

  defp change_records(change) do
    key = {QuestHoldouts, :index}
    QuestHoldouts.all()
    %{all: all} = index = :persistent_term.get(key)
    on_exit(fn -> :persistent_term.put(key, index) end)
    all = Enum.map(all, change)
    :persistent_term.put(key, %{index | all: all, by_objective: Map.new(all, &{&1.objective_id, &1})})
  end

  # How many of a creature's shouts of a moment the listener has heard.
  defp cries(name, on, creature) do
    [%{text_ids: texts}] =
      for %{on: ^on} = c <- QuestHoldouts.get(elem(hd(@stones), 0)).cries, creature in c.creature_ids, do: c

    Enum.count(bubbles(name), &(&1 in texts))
  end

  # The bubbles of one unit, in order.
  defp said_by(zone, guid), do: for({_, {:say, ^guid, {:line, text}}} <- actions(zone), do: text)

  defp via({world, instance}), do: Instance.via_tuple(world, instance)

  # (the client says it talks to a unit without an activate spell: ClientEntityInteract)
  defp talk_to_polovic(zone, guid) do
    [polovic] = creatures_of(zone, @polovic, pool(), 15.0)
    Instance.entity_interact(zone, guid, polovic.entity.guid)
  end

  # The living attackers of the pool, once all `count` are there.
  defp torine(zone, count) do
    ids = [@guardian, @demetra]

    assert eventually(fn -> length(alive(zone, ids, pool())) == count end, @patience),
           "#{length(alive(zone, ids, pool()))} of #{count}"

    alive(zone, ids, pool())
  end

  defp kneeling?(zone) do
    [%{spell: spell}] = QuestHoldouts.get(@pool_step).poses

    Enum.any?(creatures_of(zone, @polovic, pool(), 15.0), fn c ->
      Enum.any?(Map.get(c, :auras, %{}), fn {_, a} -> a.spell4_id == spell end)
    end)
  end

  # Where a creature is now, on its way too.
  defp standing(zone, creature) do
    [c | _] = creatures_of(zone, creature, pool(), 200.0)
    CreatureCombat.current_position(c, System.monotonic_time(:millisecond))
  end

  defp times_said(zone, text_id),
    do: Enum.count(actions(zone), &match?({_, {:say, _, {_, ^text_id}}}, &1))

  # A player of "Last One In, Shut the Door" beside a console.
  defp in_exo_lab(zone, id, console, progress, conn \\ connection()) do
    save(id, @exo_lab, 1, progress)

    hardy(zone, conn,
      id: id,
      position: beside(console),
      character: [level: 13],
      health: 5_000_000
    )
  end

  defp beside({step, _, _, _}), do: QuestHoldouts.get(step).position

  # How far a console's attackers chase: 80 m and the distance on the ground from its place to the farthest point they
  # come from (97.5 m at the first console, 101.1 m at the second).
  defp leash({step, _, _, _}) do
    %{position: {px, _, pz}, waves: waves} = QuestHoldouts.get(step)

    far =
      for %{from: from} <- waves, point <- from, point != nil do
        {x, z} = if tuple_size(point) == 3, do: {elem(point, 0), elem(point, 2)}, else: point
        :math.sqrt((x - px) ** 2 + (z - pz) ** 2)
      end

    80.0 + Enum.max(far)
  end

  defp use_console(zone, guid, {_, creature, _, _} = console) do
    [unit] = creatures_of(zone, creature, beside(console), 15.0)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  # The living attackers at a console, once all `count` are there.
  defp security(zone, console, count) do
    assert eventually(fn -> length(security(zone, console)) == count end, @patience),
           "#{length(security(zone, console))} of #{count}"

    security(zone, console)
  end

  defp security(zone, console) do
    for id <- [@scientist, @probe, @augmentor],
        c <- creatures_of(zone, id, beside(console), 35.0),
        c.entity.health > 0,
        do: c
  end

  # The StandState a console is created in for who comes into view.
  defp screen(zone, {_, creature, _, _} = console) do
    [%{spawn_def: spawn_def}] = creatures_of(zone, creature, beside(console), 5.0)
    Enum.find_value(spawn_def[:stat_overrides] || [], &(&1.stat_id == 12 and &1.value))
  end

  # What the red Caretakers said, `{who, text}`.
  defp muttered(zone), do: bubbles(zone, [23_582, 23_583])

  # The lines creatures said over their heads, `{who, text}`.
  defp bubbles(zone, creatures) do
    for {_, {:say, {:creature_id, who}, {:line, text}}} <- actions(zone),
        who in creatures,
        do: {who, text}
  end

  # The check every 2 s starts a holdout too, for who stands at its place: from here on only `check/1` runs it.
  defp hold_check(zone), do: hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
  defp check(zone), do: trigger(zone, "QuestHoldouts", :on_timer, [:check, nil])

  defp stand_state(timeout \\ @patience) do
    r = PacketReader.new(await_packet(:server_entity_stand_state, timeout))
    {:ok, unit, r} = PacketReader.read_bits(r, 32)
    {:ok, state, _} = PacketReader.read_bits(r, 4)
    {unit, state}
  end

  defp arena, do: QuestHoldouts.get(@trial_step).position

  # A player in the arena, on the step unless `progress` is empty.
  # A player 400 m from the arena, whose packets come as `{:other, packet}`.
  defp far_away(zone, id) do
    on_exit(fn -> MemoryStore.reset(id) end)
    test = self()
    relay = spawn_link(fn -> relay(test) end)
    {x, y, z} = arena()
    character = [level: 37, faction_id: 166, race: 5]
    enter(zone, connection(relay), id: id, position: {x + 400.0, y, z}, character: character)
  end

  defp challenger(zone, id, progress \\ [0]) do
    if progress != [], do: save(id, @trial, 1, progress)
    character = [level: 37, faction_id: 166, race: 5]

    guid =
      hardy(zone, connection(),
        id: id,
        position: arena(),
        character: character,
        health: 5_000_000
      )

    # (its attackers fight for as long as a slow machine takes)
    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp sees?(zone, guid, unit),
    do: not MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)

  defp grasp(zone, guid) do
    [sword] = creatures_of(zone, @sword, arena(), 5.0)
    Instance.activate_unit(zone, guid, sword.entity.guid)
  end

  # The trial's attackers who have not given up, once all `count` are there.
  defp fighters(zone, count) do
    fighting = fn ->
      for c <- alive(zone, [@aspirant, @petitioner], arena()),
          not match?(%{script_flags: %{yielded: true}}, c),
          do: c
    end

    assert eventually(fn -> length(fighting.()) == count end, @patience),
           "#{length(fighting.())} of #{count}"

    fighting.()
  end

  defp creature(zone, guid),
    do:
      Enum.find(
        Instance.creatures_in_range(zone, arena(), 100.0, true),
        &(&1.entity.guid == guid)
      )

  defp coffin, do: QuestHoldouts.get(@memorial_step).position

  defp collect_states(acc) do
    receive do
      {:carver, state} -> collect_states([state | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  # Who `QuestHoldouts` saw at the memorial at its last check.
  defp noticed(zone, step \\ @memorial_step), do: Map.get(script_state(zone, "QuestHoldouts").near, step, [])

  defp mourner(zone, id, position \\ nil, conn \\ connection()) do
    save(id, @memorial, 1, [0])

    hardy(zone, conn,
      id: id,
      position: position || coffin(),
      character: [level: 10],
      health: 5_000_000
    )
  end

  defp talk_to_holt(zone, guid) do
    [holt] = creatures_of(zone, @holt, coffin(), 15.0)
    Instance.activate_unit(zone, guid, holt.entity.guid)
  end

  # The living attackers of the memorial, once all `count` are there.
  defp throgs(zone, count) do
    ids = [@carver, @pounder, @breaker, @gunner]

    assert eventually(fn -> length(alive(zone, ids, coffin())) == count end, @patience),
           "#{length(alive(zone, ids, coffin()))} of #{count}"

    alive(zone, ids, coffin())
  end

  # The people given a pose spell, and those it was taken off again, in that order.
  defp cowering(zone),
    do:
      Enum.sort(
        for {_, {:apply_aura, {:creature_id, who}, _spell}} <- actions(zone), uniq: true, do: who
      )

  # The mourners who have a pose's aura.
  defp posed(zone) do
    poses =
      for pose <- QuestHoldouts.get(@memorial_step).poses, do: {pose.creature_id, pose.spell}

    Enum.sort(
      for {who, spell} <- poses,
          c <- creatures_of(zone, who, coffin(), 15.0),
          Enum.any?(Map.get(c, :auras, %{}), fn {_, aura} -> aura.spell4_id == spell end),
          do: who
    )
  end

  defp risen(zone),
    do:
      for(
        {_, {:remove_aura, {:creature_id, who}, _, :any}} <- actions(zone),
        uniq: true,
        do: who
      )

  defp in_use(timeout \\ @patience), do: in_use_of(await_packet(:server_unit_in_use, timeout))

  defp in_use_of(data) do
    r = PacketReader.new(data)
    {:ok, unit, r} = PacketReader.read_bits(r, 32)
    {:ok, in_use, _} = PacketReader.read_bits(r, 1)
    {unit, in_use}
  end

  defp said?(zone, text_id),
    do: Enum.any?(actions(zone), fn {_, action} -> match?({:say, _, {_, ^text_id}}, action) end)

  # A mourner's speech bubble.
  defp cried?(zone, text_id) do
    Enum.any?(actions(zone), fn
      {_, {:say, {:creature_id, who}, {:line, ^text_id}}} -> who in @citizens
      _ -> false
    end)
  end

  defp zone(context, world \\ nil) do
    world = world || context[:world] || 51
    id = 83_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # Built once, as the server starts; on a busy machine it leaves them to the first zone that asks, which then answers
    # nobody for longer than a call waits.
    BezgelorWorld.Quest.Relations.warm()
    BezgelorWorld.Quest.ObjectiveRules.pass_through_units()

    # The map scripts of the world as production binds them.
    scripts = for {module, args} <- Registry.lookup(:map, world), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: world,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: scripts,
        load_timeout: 60_000
      )

    {:ok, id: id, zone: zone}
  end

  defp scale_time(scale) do
    Application.put_env(:bezgelor_world, :holdout_time_scale, scale)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
  end

  # A holdout at a twentieth of its time sends the next wave 1.5 s after the last and is over in 9 s, sooner than a busy
  # machine gets to kill a wave. From here on the run starts no timer of `min_ms` or more. The hold cancels the running
  # ones that still have `min_ms` left and keeps the others, so it has to come before the clock's timer runs below
  # `min_ms`: the tests that kill waves run at a fifth of the time and hold the timers of 3 s or more, which gives it
  # about 4.6 s after the run starts (the clock's next wave comes 6 s after the first, 7 s in Ravenous Dusk); those of
  # "Terminated!" run at 0.35 of it. The test of
  # the pause after a cleared wave runs at a half and holds those of 10 s or more (9.25 s).
  defp stop_clock(zone, min_ms \\ 1_000) do
    run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
    assert run, "no holdout runs"
    hold_timers(zone, run.id, min_ms)
  end

  defp save(id, quest, state, progress),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: progress,
        checklist: %{},
        reset: nil
      })

  defp accept(zone, guid, quest),
    do: assert({:ok, _} = Instance.quest_command(zone, guid, {:add, quest}))

  defp objectives(id, quest) do
    with %{objectives: objectives} <- Enum.find(MemoryStore.load(id), &(&1.id == quest)),
         do: objectives
  end

  defp alive(zone, ids, at),
    do: for(id <- ids, c <- creatures_of(zone, id, at, 70.0), c.entity.health > 0, do: c)

  # The living attackers of the wave just released, once all `count` are there.
  defp wave_units(zone, ids, count) do
    at =
      if @ghoul in ids,
        do: QuestHoldouts.get(@dusk_step).position,
        else: QuestHoldouts.get(@gate_step).position

    assert eventually(fn -> length(alive(zone, ids, at)) == count end, @patience),
           "#{length(alive(zone, ids, at))} of #{count}"

    alive(zone, ids, at)
  end

  defp kill(zone, units, guid),
    do: for(c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000))

  defp next_wave(timeout \\ @patience) do
    r = PacketReader.new(await_packet(:server_path_soldier_hold_out_next_wave, timeout))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  defp ending(timeout \\ @patience) do
    decode_ending(await_packet(:server_path_soldier_holdout_end, timeout))
  end

  defp decode_ending(data) do
    r = PacketReader.new(data)
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  # ServerPathSoldierHoldoutStatus: event 14, a list of units (none here), unit 32, boss 1, mode 32, clock 32, wave 32.
  defp status(data) do
    r = PacketReader.new(data)
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, 0, r} = PacketReader.read_bits(r, 32)
    {:ok, _unit, r} = PacketReader.read_bits(r, 32)
    {:ok, _boss, r} = PacketReader.read_bits(r, 1)
    {:ok, mode, r} = PacketReader.read_bits(r, 32)
    {:ok, _clock, r} = PacketReader.read_bits(r, 32)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    %{event: event, mode: mode, wave: wave}
  end

  defp relay(test) do
    receive do
      message -> send(test, {:other, message})
    end

    relay(test)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt(:math.pow(x1 - x2, 2) + :math.pow(y1 - y2, 2) + :math.pow(z1 - z2, 2))
end
