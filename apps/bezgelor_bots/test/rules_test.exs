defmodule BezgelorBots.RulesTest do
  @moduledoc "The pure rules of the server's half: talking, activity, names, reasons."
  use ExUnit.Case, async: true

  alias BezgelorBots.{CastResult, ChatRules, Manager, Names, View}

  describe "talking" do
    test "a line near the bot every 5 minutes, one in its group every 30 seconds" do
      {:ok, rules} = ChatRules.allow(%ChatRules{}, :say, "hi", 0)
      assert {:wait, 1} = ChatRules.allow(rules, :say, "hi", 299_999)
      assert {:ok, _} = ChatRules.allow(rules, :say, "hi", 300_000)
      {:ok, rules} = ChatRules.allow(rules, :party, "hi", 0)
      assert {:wait, 1} = ChatRules.allow(rules, :party, "hi", 29_999)
      assert {:ok, _} = ChatRules.allow(rules, :party, "hi", 30_000)
    end

    test "a whisper only to who whispered within 10 minutes, whatever the case of the name" do
      rules = ChatRules.heard(%ChatRules{}, "Some Person", 0)
      assert {:ok, _} = ChatRules.allow(rules, :whisper, {"some person", "hi"}, 600_000)
      assert :no = ChatRules.allow(rules, :whisper, {"Some Person", "hi"}, 600_001)
      assert :no = ChatRules.allow(rules, :whisper, {"Another", "hi"}, 1)
    end

    test "the server says once an hour what the bot is, and not after the program answered" do
      assert {true, rules} = ChatRules.label(%ChatRules{}, "Ann", 0)
      assert {false, _} = ChatRules.label(rules, "Ann", 3_599_999)
      assert {true, _} = ChatRules.label(rules, "Ann", 3_600_000)
      assert {true, _} = ChatRules.label(rules, "Ben", 1)

      {:ok, answered} =
        ChatRules.allow(ChatRules.heard(%ChatRules{}, "Ann", 0), :whisper, {"Ann", "hi"}, 1)

      assert {false, _} = ChatRules.label(answered, "Ann", 2)
    end
  end

  describe "how awake the bots are" do
    @activity %{max_hot: 2, max_warm_share: 0.5, min_warm: 1, throttle: true}
    defp bot(changes), do: Map.merge(%{near: false, tier: "warm", world: 1}, Map.new(changes))
    defp count(tiers), do: tiers |> Map.values() |> Enum.frequencies()

    test "near people hot, up to a number; the rest warm, up to a share; the others parked" do
      online = Map.new(1..10, &{&1, bot(near: &1 <= 3)})

      assert count(Manager.tiers(online, @activity, %{})) == %{
               "hot" => 2,
               "warm" => 5,
               "parked" => 3
             }
    end

    test "a few bots without people are all awake" do
      online = Map.new(1..3, &{&1, bot([])})
      assert count(Manager.tiers(online, %{@activity | min_warm: 20}, %{})) == %{"warm" => 3}
    end

    test "a busy zone parks its own; they wake only once it has room, and hot ones are never parked" do
      online = %{1 => bot([]), 2 => bot(tier: "parked"), 3 => bot(near: true), 4 => bot(world: 2)}
      tiers = fn load -> Manager.tiers(online, %{@activity | min_warm: 20}, %{1 => load}) end
      assert tiers.(0.9) == %{1 => "parked", 2 => "parked", 3 => "hot", 4 => "warm"}
      assert tiers.(0.7) == %{1 => "warm", 2 => "parked", 3 => "hot", 4 => "warm"}
      assert tiers.(0.5) == %{1 => "warm", 2 => "warm", 3 => "hot", 4 => "warm"}
    end

    test "who is awake stays awake: the share does not pass round" do
      online = Map.new(1..10, &{&1, bot(tier: if(&1 > 5, do: "warm", else: "parked"))})
      tiers = Manager.tiers(online, @activity, %{})
      assert for({id, "warm"} <- tiers, do: id) |> Enum.sort() == [6, 7, 8, 9, 10]
    end
  end

  test "every race has names, and each is one a person could have" do
    for race <- [1, 3, 4, 5, 12, 13, 16], _ <- 1..200 do
      assert Names.random(race) =~ ~r/^[A-Z][a-z]{1,11} [A-Z][a-z]{2,11}$/
    end
  end

  test "a refusal's code has a word" do
    assert Enum.map([0x0E, 0x0F, 0x33, 0xA7, 0xB1, 77, 0xA6, 0x22, 500], &CastResult.name/1) ==
             ~w(cooldown cooldown no_resource no_resource no_resource controlled no_line_of_sight moving other)
  end

  describe "what the bot sees" do
    defp seen(view, name, message), do: View.apply(view, name, message)

    test "a hit says whose cast it was" do
      start = %{
        cast_id: 5,
        caster_id: 9,
        spell4_id: 1,
        target_id: 1,
        telegraphs: [],
        pressed: true
      }

      {view, _} = seen(%View{guid: 1}, :server_spell_start, start)
      go = %{cast_id: 5, targets: [%{unit_id: 1, hits: [%{damage: 4, shield: 0, killed: false}]}]}
      assert {_, [["damage", 1, %{by: 9, amount: 4}]]} = seen(view, :server_spell_go, go)
      assert {_, [["damage", 1, %{by: nil}]]} = seen(view, :server_spell_go, %{go | cast_id: 6})
    end

    test "the bot's own unit has another id after a change of world, and is no unit in view" do
      view = %View{guid: 10, character_id: 7, units: %{3 => %{}}}
      world = %{world_id: 51, position: {1.0, 2.0, 3.0}, yaw: 0.0}
      {view, _} = seen(view, :server_change_world, world)

      own = %{
        guid: 20,
        type: 20,
        model: %{character_id: 7, name: "Me"},
        stats: %{},
        properties: %{},
        position: {4.0, 5.0, 6.0},
        yaw: 1.0
      }

      assert {view, []} = seen(view, :server_entity_create, own)
      {view, _} = seen(view, :server_player_changed, %{guid: 20})
      assert %{guid: 20, units: units, position: {4.0, 5.0, 6.0}} = view
      assert units == %{}
    end

    test "the action set of another specialisation does not replace the one it plays" do
      {view, _} = seen(%View{}, :server_action_set, %{spec: 0, abilities: %{0 => 900}})

      assert {%{abilities: %{0 => 900}}, []} =
               seen(view, :server_action_set, %{spec: 1, abilities: %{}})
    end

    test "only a person near it, or in its group, makes it hot" do
      player = %{kind: "player", bot: false, position: {100.0, 0.0, 0.0}}
      at = fn unit, range -> View.near_person?(%View{guid: 1, units: %{2 => unit}}, range) end
      assert at.(player, 150.0)
      refute at.(player, 50.0)
      refute at.(%{player | bot: true}, 150.0)

      group = fn name ->
        %{id: 1, leader: 1, members: %{11 => %{name: "Me"}, 12 => %{name: name}}}
      end

      assert View.near_person?(%View{character_id: 11, group: group.("Ann")}, 50.0)
      refute View.near_person?(%View{character_id: 11, group: group.("Ann [bot]")}, 50.0)
    end
  end
end
