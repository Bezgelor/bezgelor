defmodule BezgelorWorld.DeathRulesTest do
  @moduledoc "The pure rules of dying (`BezgelorWorld.Death`) and of Holo-Crypt places (`BezgelorWorld.HoloCrypt`)."
  use ExUnit.Case, async: false

  alias BezgelorWorld.{Death, HoloCrypt, TalkingHeads}

  setup do
    saved = {Application.get_env(:bezgelor_world, :death_penalty), Application.get_env(:bezgelor_world, :death_overrides)}
    Application.delete_env(:bezgelor_world, :death_overrides)

    on_exit(fn ->
      {mode, overrides} = saved
      if mode, do: Application.put_env(:bezgelor_world, :death_penalty, mode), else: Application.delete_env(:bezgelor_world, :death_penalty)
      Application.put_env(:bezgelor_world, :death_overrides, overrides || %{})
    end)

    :ok
  end

  describe "the two configurations" do
    test "gentle is the default: 5 s countdown, 2 min cooldown, 10 copper a level, 10 min auto-release" do
      Application.delete_env(:bezgelor_world, :death_penalty)
      assert Death.mode() == :gentle
      v = Death.values()
      assert v.countdown_ms == 5_000
      assert v.wake_here_cooldown_ms.(0) == 120_000 and v.wake_here_cooldown_ms.(1) == 120_000
      assert v.force_rez_ms == 600_000
      assert Death.wake_here_cost(3) == 30 and Death.wake_here_cost(50) == 500
    end

    test "retail: 1 h for a free account, 30 min for Signature (patch notes 09/29/2015); token price from GameFormula 1315" do
      Application.put_env(:bezgelor_world, :death_penalty, :retail)
      v = Death.values()
      assert v.wake_here_cooldown_ms.(0) == 3_600_000
      assert v.wake_here_cooldown_ms.(1) == 1_800_000
      assert v.countdown_ms == 10_000
      assert Death.wake_here_cost(50) == 10_000
      assert Death.token_cost() == 10
    end

    test "overrides: numbers stand for constant functions" do
      Application.put_env(:bezgelor_world, :death_overrides, %{cost: 0, wake_here_cooldown_ms: 0, countdown_ms: 0})
      assert Death.wake_here_cost(50) == 0
      assert Death.values().wake_here_cooldown_ms.(1) == 0
    end
  end

  describe "options and checks" do
    test "open world: Wake Here and Holo-Crypt, the token while Wake Here cools down; instances: Holo-Crypt and Exit" do
      assert Death.options(:open, 0, false) == 0x03
      assert Death.options(:open, 5_000, false) == 0x43
      assert Death.options(:open, 0, true) == 0x07
      assert Death.options(:instance, 0, false) == 0x22
      assert Death.place(426) == :open
      assert Death.place(3173) == :instance
    end

    test "check: the countdown first, then cooldown, money, the token's own rule, a pending request" do
      d = %{options: 0x43, countdown_until: 1_000, caster_request: nil}
      p = %{cooldown_left_ms: 0, credits: 100, cost: 30}
      assert Death.check(:wake_here, d, 999, p) == {:error, :countdown}
      assert Death.check(:wake_here, d, 1_000, p) == :ok
      assert Death.check(:wake_here, d, 1_000, %{p | credits: 10}) == {:error, :insufficient_credits}
      assert Death.check(:wake_here, d, 1_000, %{p | cooldown_left_ms: 1}) == {:error, :cooldown}
      assert Death.check(:wake_here_token, d, 1_000, p) == {:error, :not_cooling_down}
      assert Death.check(:wake_here_token, d, 1_000, %{p | cooldown_left_ms: 1}) == :ok
      assert Death.check(:caster, d, 1_000, p) == {:error, :not_offered}
      assert Death.check(:exit_instance, d, 1_000, p) == {:error, :not_offered}
      assert Death.check(nil, d, 1_000, p) == {:error, :unknown_option}
    end

    test "check: an instance's Holo-Crypt is refused while a member of the group fights; the open world's is not" do
      d = %{options: 0x22, countdown_until: 0, caster_request: nil, place: :instance}
      p = %{cooldown_left_ms: 0, credits: 0, cost: 0, group_in_combat?: true}
      assert Death.check(:holocrypt, d, 1, p) == {:error, :group_in_combat}
      assert Death.check(:exit_instance, d, 1, p) == :ok
      assert Death.check(:holocrypt, d, 1, %{p | group_in_combat?: false}) == :ok
      assert Death.check(:holocrypt, %{d | options: 0x03, place: :open}, 1, p) == :ok
      assert Death.refusal_text(:group_in_combat) =~ "group is in combat"
      assert Death.refusal_text(:countdown) == nil
    end
  end

  describe "Holo-Crypt places" do
    test "open world: the nearest Holo-Crypt unit or faction terminal" do
      crypt = %{position: {100.0, 0.0, 100.0}, yaw: 0.0}
      far = %{world_id: 426, position: {900.0, 0.0, 900.0}, yaw: 0.0, faction: 0, name: "Far Terminal", zone_id: 1}
      dominion = %{world_id: 426, position: {10.0, 0.0, 10.0}, yaw: 0.0, faction: 2, name: "Dominion Terminal", zone_id: 1}
      ctx = %{world_id: 426, position: {0.0, 0.0, 0.0}, faction_id: 167, crypts: [crypt], terminals: [far, dominion]}

      assert {:ok, %{position: {100.0, 0.0, 100.0}, world_id: 426}, "the Holo-Crypt"} = HoloCrypt.open_world(ctx)
      assert {:ok, _, "the Holo-Crypt at Far Terminal"} = HoloCrypt.open_world(%{ctx | crypts: []})
      assert HoloCrypt.open_world(%{ctx | crypts: [], terminals: [dominion]}) == nil
    end

    test "instance: the start, then named Holo-Crypts and defeated bosses once their objectives succeeded" do
      doc = %{
        "entrances" => [%{"kind" => "start", "position" => [0.0, 0.0, 0.0], "yaw" => 0.0, "world_id" => 382}],
        "objectives" => [
          %{"objective_id" => 4867, "type" => 5, "text" => "Enable the Invoker's Holocrypt", "position" => [-298.78, 9.42, 232.86]},
          %{"objective_id" => 312, "type" => 0, "creature_ids" => [17_160], "text" => "Defeat Blade-Wind the Invoker", "position" => [-88.5, -11.51, 123.56]},
          %{"objective_id" => 5343, "type" => 5, "text" => "Kill Enemies", "position" => [-290.0, 9.0, 230.0]}
        ],
        "encounters" => [%{"id" => "blade_wind", "objective_id" => 312}]
      }

      ctx = %{world_id: 382, position: {-300.0, 9.0, 230.0}, instance: doc}
      assert {:ok, %{position: {+0.0, +0.0, +0.0}}, _} = HoloCrypt.instance(ctx, fn _ -> false end)
      assert {:ok, %{position: {-298.78, 9.42, 232.86}}, _} = HoloCrypt.instance(ctx, &(&1 == 4867))
      # (the client's marker lies 0.85 m under the floor of his room)
      assert {:ok, %{position: {-88.5, -10.6, 123.56}}, _} =
               HoloCrypt.instance(%{ctx | position: {-90.0, -11.0, 120.0}}, &(&1 == 312))

      assert for({id, _} <- HoloCrypt.checkpoints(doc), do: id) == [4867, 312]
    end

    # GitHub #3124: the instance data holds no texts, only ids; its encounters name the bosses' objectives.
    test "instance: a defeated boss of the real dungeons is a place to wake (Kel Voreth: Drokk's, not the start)" do
      ctx = %{world_id: 1336, position: {-24.77, -736.46, 990.32}}
      wake = fn succeeded -> HoloCrypt.instance(ctx, &(&1 in succeeded)) end

      assert {:ok, %{world_id: 1336, position: {116.54, -873.84, 64.87}}, _} = wake.([])
      assert {:ok, %{position: {195.41, -899.36, 225.65}}, _} = wake.([444])
      assert {:ok, %{position: {596.36, -882.84, 976.53}}, _} = wake.([444, 446])
      # an optional boss counts (Darkwitch Gurka); other optional work and the challenges do not
      assert {:ok, %{position: {718.45, -858.71, 719.6}}, _} = wake.([453])
      assert {:ok, %{position: {116.54, -873.84, 64.87}}, _} = wake.([445, 447, 450, 847, 975])

      checkpoints = fn world_id ->
        world_id
        |> BezgelorData.Instances.for_world()
        |> HoloCrypt.checkpoints()
        |> Enum.map(&elem(&1, 0))
        |> Enum.sort()
      end

      # Every boss, whatever verb its objective begins with, the optional ones too: the Ruins of Kel Voreth,
      # Skullcano, Stormtalon's Lair (its two Holo-Crypt objectives too), the Sanctuary of the Swordmaiden. Skash's
      # challenge (1504) is not a second place of his.
      assert checkpoints.(1336) == [444, 446, 449, 453]
      assert checkpoints.(1263) == [321, 322, 323, 324, 440]
      assert checkpoints.(382) == [312, 313, 314, 556, 558, 828, 4867]
      assert checkpoints.(1271) == [479, 480, 483, 486, 492, 493, 494, 500, 504, 629, 639, 1366]
      # The rooms of the Ultimate Protogames are islands: the start only.
      assert checkpoints.(2980) == []
      # The marker of "Bigtime" Zorgg (Crimelords of Whitevale, 1377) is inside a landing pad.
      assert 1376 in checkpoints.(1323) and 1377 not in checkpoints.(1323)
    end

    test "instance: Selene's place is the temple floor, eight metres over the client's marker" do
      ctx = %{world_id: 1271, position: {4241.0, -785.0, -3310.0}}

      assert {:ok, %{position: {4241.08, -785.8, -3316.56}}, _} =
               HoloCrypt.instance(ctx, &(&1 == 492))
    end

    test "instance: where the data places Holo-Crypts the dead wake in front of the nearest (Protogames Academy)" do
      # The stations are placed and turned by hand on the client (`routes.holocrypts`), so they are read from the data:
      # the first platform's, Gromka's platform's, the Seminar's and the Review Zone's.
      %{"wake_m" => ahead, "stations" => stations} = BezgelorData.Instances.for_world(3173)["routes"]["holocrypts"]
      assert length(stations) == 4
      [first, second | _] = for %{"position" => [x, y, z], "yaw" => yaw} <- stations, do: {{x, y, z}, yaw}

      # `wake_m` in front of the station, on its level, with its facing
      woken_at = fn {{x, y, z}, yaw}, {wx, wy, wz}, {facing, _, _} ->
        assert facing == yaw
        assert wy == y
        assert_in_delta :math.sqrt((wx - x) ** 2 + (wz - z) ** 2), ahead, 0.02
        assert_in_delta wx, x - :math.sin(yaw) * ahead, 0.02
        assert_in_delta wz, z - :math.cos(yaw) * ahead, 0.02
      end

      # dead beside Invulnotron's anchor: in front of the first platform's Holo-Crypt, whatever objectives succeeded
      ctx = %{world_id: 3173, position: {-24_330.6, -974.09, -28_917.8}}
      assert {:ok, %{position: at, rotation: rotation}, _} = HoloCrypt.instance(ctx, fn _ -> false end)
      woken_at.(first, at, rotation)
      assert {:ok, %{position: ^at}, _} = HoloCrypt.instance(ctx, fn _ -> true end)
      # dead beside Gromka's anchor: in front of her platform's
      gromka = %{ctx | position: {-24_424.6, -974.09, -28_788.1}}
      assert {:ok, %{position: at, rotation: rotation}, _} = HoloCrypt.instance(gromka, fn _ -> false end)
      woken_at.(second, at, rotation)
    end

    test "the Holo-Crypt units of the world's spawns are their side's (two of the Dominion's in Wilderrun)" do
      %{creature_spawns: spawns} = BezgelorData.Store.get_creature_spawns(22) |> elem(1)
      %{position: [x, y, z]} = Enum.find(spawns, &(&1.creature_id == 47_882))
      ctx = %{world_id: 22, position: {x, y, z}, terminals: [], player_zone: nil}
      assert {:ok, %{position: at}, "the Holo-Crypt"} = HoloCrypt.open_world(Map.put(ctx, :faction_id, 166))
      assert at == {x, y, z}
      assert {:ok, %{position: at}, "the Holo-Crypt"} = HoloCrypt.open_world(Map.put(ctx, :faction_id, 167))
      assert at != {x, y, z}
    end
  end

  describe "talking heads (pure)" do
    test "matching, once-per-player arrivals, specs and the faction filter" do
      triggers = [
        %{"id" => "a", "on" => "enter", "play" => %{"messages" => [3940, 3953]}},
        %{"id" => "b", "on" => "unit_death", "creature_ids" => [1, 2], "play" => %{"messages" => [7438]}},
        %{"id" => "c", "on" => "near", "position" => [0.0, 0.0, 0.0], "radius" => 10.0, "play" => %{"messages" => [3726]}},
        %{"id" => "d", "on" => "event_finish", "event_id" => 594, "result" => "success", "medal" => 3, "play" => %{"messages" => [7371]}},
        %{"id" => "e", "on" => "player_death", "play" => %{"random_text_ids" => [656_103, 656_104], "creature_id" => 65_788}}
      ]

      assert [%{"id" => "a"}] = TalkingHeads.matching(triggers, :enter)
      assert [%{"id" => "b"}] = TalkingHeads.matching(triggers, {:unit_death, 2})
      assert [] = TalkingHeads.matching(triggers, {:unit_death, 3})
      assert [%{"id" => "c"}] = TalkingHeads.matching(triggers, {:near, {3.0, 0.0, 4.0}})
      assert [] = TalkingHeads.matching(triggers, {:near, {30.0, 0.0, 4.0}})
      assert [%{"id" => "d"}] = TalkingHeads.matching(triggers, {:event_finish, 594, :success, 3})
      assert [] = TalkingHeads.matching(triggers, {:event_finish, 594, :success, 1})
      assert TalkingHeads.once_per_player?(hd(triggers))

      [_, _, _, _, bank] = triggers
      assert [{:text, 656_103, 65_788, %{}}] = TalkingHeads.resolve(TalkingHeads.spec(bank), &hd/1)

      lines = TalkingHeads.resolve(TalkingHeads.spec(hd(triggers)))
      exile = TalkingHeads.packets(lines, %{faction: 167})
      dominion = TalkingHeads.packets(lines, %{faction: 166})
      assert Enum.map(exile, & &1.communicator_messages_id) == [3953]
      assert Enum.map(dominion, & &1.communicator_messages_id) == [3940]
    end

    # GitHub #3907: Spigo's 243371, "Thanks, $(player.name).", came out as "Thanks, .".
    test "a line that speaks to the player carries them, any other line nobody" do
      player = %{guid: 7, name: "Ab", level: 50, race: 1, class: 2, faction: 167, path: 0}
      lines = [{:text, 243_371, 27_647, %{}}, {:text, 656_103, 65_788, %{}}]

      assert [%{actors: [%{token: "player", unit_id: 7, name: "Ab", class: 2, race: 1}]}, %{actors: []}] =
               TalkingHeads.packets(lines, player)

      # (without the unit, as a caller that only knows the faction)
      assert [%{actors: []}, %{actors: []}] = TalkingHeads.packets(lines, %{faction: 167})
    end
  end
end
