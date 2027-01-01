defmodule Bezgelor.Runs.StoryTest do
  @moduledoc """
  Notes in, events out (`Bezgelor.Runs.Story`). Every event any test here makes is checked
  against the protocol's schema, and that it could stand where it does: nothing is used before it was
  introduced, and the clock never goes back.
  """
  use ExUnit.Case, async: true

  alias Bezgelor.Runs.{Story, FeedSchema}

  @moduletag :no_client_data

  defmodule Names do
    def place(%{kind: :bosses, boss: boss}), do: creature(boss)
    def place(_), do: "Stormtalon's Lair"
    def creature(id), do: "Creature #{id}"
    def ability(id), do: "Ability #{id}"
    def item(id), do: "Item #{id}"

    def encounters(%{kind: :instance}),
      do: %{
        17_160 => %{id: "blade", name: "Blade-Wind"},
        900 => %{id: "council", name: "The Council"},
        901 => %{id: "council", name: "The Council"}
      }

    def encounters(_), do: %{}
  end

  # Guids: players 1 to 9, a boss 100, others above.
  @ann 1
  @bo 2
  @boss 100
  @wolf 101

  defp story(about \\ %{}) do
    Story.new(
      Map.merge(
        %{world_id: 382, kind: :instance, difficulty: 0, version: "1.2.15", names: Names},
        about
      )
    )
    |> Story.tell([
      {:enter, 0, @ann, 11, 1, 20},
      {:enter, 0, @bo, 12, 4, 20},
      {:unit, 0, @boss, 17_160, true},
      {:unit, 0, @wolf, 500, false}
    ])
  end

  defp hit(t, from, to, n \\ 100, spell \\ 7, detail \\ {0, 0, 0, 1, false, false, false}),
    do: {:hit, t, from, to, n, spell, detail}

  # The events so far, checked.
  defp events(story) do
    {events, _} = Story.take(story)
    check(events)
    events
  end

  defp check(events) do
    for event <- events, do: assert(FeedSchema.complaints(Jason.encode!(event)) == [])
    assert events == Enum.sort_by(events, & &1.t), "the clock goes back"

    Enum.reduce(events, MapSet.new(), fn event, known ->
      for key <- [:from, :to, :by],
          ref = event[key],
          do: assert(MapSet.member?(known, ref), "#{ref} is used before it is introduced")

      if event.e in ~w(hit heal miss interrupt death) and event[:ability],
        do: assert(MapSet.member?(known, event.ability))

      for ref <- Map.keys(event[:of] || %{}) ++ (event[:units] || []),
          do: assert(MapSet.member?(known, ref))

      if event[:guild], do: assert(MapSet.member?(known, event.guild))
      if event.e in ~w(player unit ability guild), do: MapSet.put(known, event.id), else: known
    end)
  end

  defp only(events, kind), do: Enum.filter(events, &(&1.e == kind))
  defp kinds(events), do: Enum.map(events, & &1.e)

  describe "boss loot" do
    test "one stack, one reference, and only successful deliveries to known players" do
      story =
        Story.tell(story(), [
          hit(1, @ann, @boss),
          {:loot, 2, @wolf, 55, 444, 1},
          {:loot, 3, @boss, 56, 444, 1},
          {:fell, 4, @boss, :killed},
          {:loot, 5, @boss, 123_456, 444, 3},
          {:loot, 6, @boss, 123_456, 444, 3},
          {:loot, 7, @boss, 654_321, 444, 1},
          {:award, 7, 654_321, @bo, 1},
          {:loot, 7, @boss, 654_321, 444, 1}
        ])

      all = events(story)
      assert "loot" in hd(all).sends

      assert [
               %{fight: 1, boss: "u1", drop: "d1", item: 444, count: 3, name: "Item 444"} = first,
               %{drop: "d2", item: 444, count: 1, to: "p2"}
             ] = only(all, "loot")

      refute Map.has_key?(first, :to)
      refute Jason.encode!(all) =~ "123456"

      {_, next} = Story.take(story)

      notes = [
        {:award, 8, 123_456, @ann, 1},
        {:award, 9, 123_456, @bo, 3},
        {:award, 10, 123_456, 999, 1},
        {:award, 11, 123_456, @bo, 1},
        {:award, 12, 123_456, @bo, 1}
      ]

      all = events(Story.tell(story, notes))

      assert [%{drop: "d1", to: "p1", count: 1}, %{drop: "d1", to: "p2", count: 1}] =
               only(all, "award")

      assert Story.tell(next, notes).pending == %{}
    end

    test "a pickup on the next tick keeps its own time even in the same feed batch" do
      all =
        story()
        |> Story.tell([
          hit(0, @ann, @boss),
          {:fell, 10, @boss, :killed},
          {:loot, 12, @boss, 7, 555, 1}
        ])
        |> Story.tell([{:award, 300, 7, @bo, 1}])
        |> events()

      assert [%{t: 12, drop: "d1"} = drop] = only(all, "loot")
      refute Map.has_key?(drop, :to)
      assert [%{t: 300, drop: "d1", to: "p2"}] = only(all, "award")
    end

    test "two bosses in one pull keep separate loot even when the second dies later" do
      all =
        story()
        |> Story.tell([
          {:unit, 0, 201, 900, true},
          {:unit, 0, 202, 901, true},
          hit(1, @bo, 201),
          {:fell, 2, 201, :killed},
          {:loot, 2, 201, 88, 555, 2},
          hit(3, @bo, 202),
          {:fell, 4, 202, :killed},
          {:loot, 4, 202, 89, 556, 1},
          hit(5, @ann, @boss),
          {:award, 6, 88, @ann, 2}
        ])
        |> events()

      assert [%{fight: 1, boss: "u3", drop: "d1"}, %{fight: 1, boss: "u4", drop: "d2"}] =
               only(all, "loot")

      assert [%{drop: "d1", to: "p1", count: 2}] = only(all, "award")
    end
  end

  describe "the start" do
    test "walking in, being hurt by a fall and leaving makes no run" do
      story =
        Story.tell(story(), [
          {:hit, 5, :falling, @ann, 50, nil, nil},
          {:death, 6, @ann, :falling},
          {:alive, 7, @ann},
          {:health, 8, [{@ann, 90}], []},
          {:leave, 9, @ann}
        ])

      refute Story.opened?(story)
      assert events(Story.finish(story, 100)) == []
    end

    test "the first hit between a player and a creature is time 0: the run, who is there, their health, the hit" do
      story =
        Story.tell(story(), [
          {:health, 900, [{@ann, 80}, {@bo, 100}], []},
          hit(5_000, @wolf, @ann, 40)
        ])

      assert [run, ann, bo, health, unit, ability, hit] = events(story)

      assert %{
               e: "run",
               t: 0,
               place: %{world: 382, name: "Stormtalon's Lair"},
               kind: "instance",
               difficulty: "normal",
               version: "1.2.15"
             } = run

      assert {:ok, _, 0} = DateTime.from_iso8601(run.started)
      assert %{e: "player", id: "p1", class: "warrior", level: 20} = ann
      assert %{e: "player", id: "p2", class: "medic"} = bo
      assert health.of == %{"p1" => 80, "p2" => 100}
      assert %{e: "unit", name: "Creature 500", creature: 500} = unit
      refute Map.has_key?(unit, :boss)
      assert %{e: "ability", id: 7, name: "Ability 7"} = ability

      assert hit == %{
               e: "hit",
               t: 0,
               from: unit.id,
               to: "p1",
               n: 40,
               ability: 7,
               type: "physical"
             }
    end

    test "creatures that hit each other, and somebody unknown, make no run" do
      story =
        story()
        |> Story.tell([
          hit(5, @wolf, @boss),
          hit(6, 77, @boss),
          hit(7, @wolf, 77),
          hit(8, 77, @ann)
        ])

      refute Story.opened?(story)
      assert Story.opened?(Story.tell(story, [hit(9, @wolf, @ann)]))
    end

    test "whoever left before the start is not in it, and a heal before it is not either" do
      story =
        Story.tell(story(), [
          {:heal, 1, @bo, @ann, 5, 0, 9, nil},
          {:leave, 2, @bo},
          hit(3, @ann, @wolf)
        ])

      assert [%{id: "p1"}] = only(events(story), "player")
      assert only(events(story), "heal") == []
    end

    test "veteran, prime and a world boss" do
      run = fn about -> story(about) |> Story.tell([hit(0, @ann, @boss)]) |> events() |> hd() end
      assert run.(%{difficulty: 1}).difficulty == "veteran"
      assert run.(%{difficulty: 1, prime_level: 3}).difficulty == "prime 3"

      assert %{kind: "world_boss", place: %{name: "Creature 26732", world: 51}} =
               run.(%{kind: :bosses, boss: 26_732, world_id: 51})
    end
  end

  describe "what happens" do
    setup do
      {_, story} = story() |> Story.tell([hit(1_000, @ann, @wolf)]) |> Story.take()
      {:ok, story: story}
    end

    test "a hit with everything, and one with nothing but the amount", %{story: story} do
      assert [
               _,
               %{
                 t: 500,
                 n: 0,
                 shield: 1,
                 absorbed: 2,
                 over: 3,
                 type: "magic",
                 crit: true,
                 periodic: true,
                 multi: true,
                 ability: 8
               }
             ] =
               story
               |> Story.tell([hit(1_500, @ann, @wolf, 0, 8, {1, 2, 3, 3, true, true, true})])
               |> Story.take()
               |> elem(0)

      assert [%{e: "hit", t: 500, from: "p1", to: _, n: 9} = bare] =
               story
               |> Story.tell([hit(1_500, @ann, @wolf, 9, nil, nil)])
               |> Story.take()
               |> elem(0)

      assert map_size(bare) == 5
    end

    test "a fall, a deadly one too", %{story: story} do
      story =
        Story.tell(story, [
          {:hit, 2_000, :falling, @ann, 70, nil, nil},
          {:death, 2_000, @ann, :falling},
          {:alive, 9_000, @ann}
        ])

      assert [
               %{e: "hit", to: "p1", n: 70, fall: true} = hit,
               %{e: "death", id: "p1", fall: true} = death,
               %{e: "alive", id: "p1"}
             ] = Story.take(story) |> elem(0)

      refute Map.has_key?(hit, :from) or Map.has_key?(death, :by)
    end

    test "a death says who and with what, from the last hit", %{story: story} do
      story = Story.tell(story, [hit(2_000, @wolf, @bo, 70, 33), {:death, 2_000, @bo, @wolf}])
      assert %{id: "p2", by: _, ability: 33} = List.last(Story.take(story) |> elem(0))
      # (killed by somebody else than the last to hit: only who)
      {_, story} = Story.take(story)

      story =
        Story.tell(story, [
          {:alive, 3_000, @bo},
          hit(4_000, @wolf, @bo, 70, 33),
          {:death, 4_000, @bo, @boss}
        ])

      refute Map.has_key?(List.last(Story.take(story) |> elem(0)), :ability)
    end

    test "heals, misses and interrupts", %{story: story} do
      story =
        Story.tell(story, [
          {:heal, 2_000, @bo, @ann, 50, 6, 9, {4, true, false, true}},
          {:miss, 2_100, @wolf, @ann, 7},
          {:interrupt, 2_200, @ann, @wolf, 7},
          {:interrupt, 2_300, @ann, @wolf, nil}
        ])

      events = Story.take(story) |> elem(0)

      assert [
               %{
                 from: "p2",
                 to: "p1",
                 n: 50,
                 shield: 6,
                 over: 4,
                 crit: true,
                 multi: true,
                 ability: 9
               }
             ] = only(events, "heal")

      assert [%{to: "p1", why: "deflect", ability: 7}] = only(events, "miss")
      assert [%{from: "p1", ability: 7}, last] = only(events, "interrupt")
      refute Map.has_key?(last, :ability)
    end

    test "one who leaves and comes back is the same player", %{story: story} do
      story = Story.tell(story, [{:leave, 2_000, @bo}, {:enter, 3_000, @bo, 12, 4, 20}])
      assert [%{e: "leave", id: "p2"}, %{e: "player", id: "p2"}] = Story.take(story) |> elem(0)
    end

    test "told again who is there: nothing is said twice", %{story: story} do
      story =
        Story.tell(story, [{:enter, 2_000, @ann, 11, 1, 20}, {:unit, 2_000, @wolf, 500, false}])

      assert Story.take(story) |> elem(0) == []
    end

    test "unknown units are left out, and a hit on one altogether", %{story: story} do
      story = Story.tell(story, [hit(2_000, 555, @ann, 5, nil), hit(2_000, @ann, 555, 5, nil)])
      assert [%{to: "p1", n: 5} = hit] = Story.take(story) |> elem(0)
      refute Map.has_key?(hit, :from)
    end

    test "a sign of life every 15 seconds of quiet", %{story: story} do
      assert Story.tick(story, 15_999).out == []
      story = Story.tick(story, 16_000)
      assert [%{e: "beat", t: 15_000}] = story.out
      {_, story} = Story.take(story)
      assert Story.tick(story, 30_000).out == []
      assert [%{e: "beat"}] = Story.tick(story, 31_000).out
    end

    test "a gap says how much is missing when it's known", %{story: story} do
      assert [%{e: "gap", lost: 12, t: 0}] = Story.gap(story, 12).out
      assert [gap] = Story.gap(story, nil).out
      refute Map.has_key?(gap, :lost)
    end

    test "the clock never goes back", %{story: story} do
      story =
        story |> Story.tell([hit(5_000, @ann, @wolf)]) |> Story.tell([hit(4_000, @ann, @wolf)])

      assert Story.take(story) |> elem(0) |> Enum.map(& &1.t) == [4_000, 4_000]
    end

    test "the machine's clock may count from below zero" do
      story =
        Story.tell(story(), [hit(-900_000, @ann, @wolf), hit(-899_000, @ann, @wolf)])
        |> Story.gap(3)
        |> Story.know(%{11 => %{who: "11111111", name: "Ann"}})

      assert [%{t: 1_000}, %{e: "gap", lost: 3, t: 1_000}, %{e: "player", name: "Ann", t: 1_000}] =
               Enum.take(events(story), -3)
    end

    test "after 12 hours it has to end, and no event is later than the protocol allows", %{
      story: story
    } do
      refute Story.too_long?(story, 1_000)
      later = 1_000 + 12 * 3_600_000
      assert Story.too_long?(story, later)
      assert List.last(events_after(Story.finish(story, later + 60_000))).t == 12 * 3_600_000
    end
  end

  defp events_after(story) do
    {events, _} = Story.take(story)
    for event <- events, do: assert(FeedSchema.complaints(Jason.encode!(event)) == [])
    events
  end

  describe "people" do
    @ann_known %{
      who: "who-of-ann-1",
      name: "Ann Example",
      guild: %{id: 90_210, who: "guild-who-5", name: "Sample Guild"},
      leader: true
    }

    test "name, guild and lasting id for whoever is known; class and level alone for whoever is not" do
      story =
        story()
        |> Story.know(%{11 => @ann_known, 12 => %{name: "Bo Secret", guild: @ann_known.guild}})
        |> Story.tell([hit(0, @ann, @wolf)])

      assert [guild] = only(events(story), "guild")
      assert %{id: "g1", who: "guild-who-5", name: "Sample Guild"} = guild
      assert [ann, bo] = only(events(story), "player")
      assert %{who: "who-of-ann-1", name: "Ann Example", guild: "g1", leader: true} = ann
      assert bo == %{e: "player", t: 0, id: "p2", class: "medic", level: 20}
      refute Jason.encode!(events(story)) =~ "Secret"
    end

    test "a guild has a number of the run's own, which it keeps when it is renamed" do
      person = fn n, guild -> %{who: "who-of-nr-#{n}", name: "Nr #{n}", guild: guild} end

      [one, two] =
        for n <- [1, 2], do: %{id: 90_000 + n, who: "guild-who-#{n}", name: "Guild #{n}"}

      story =
        story()
        |> Story.know(%{11 => person.(1, one), 12 => person.(2, two)})
        |> Story.tell([hit(0, @ann, @wolf)])
        |> Story.know(%{11 => person.(1, %{one | name: "Renamed"})})

      assert [{"g1", "Guild 1"}, {"g2", "Guild 2"}, {"g1", "Renamed"}] =
               for(g <- only(events(story), "guild"), do: {g.id, g.name})

      refute Jason.encode!(events(story)) =~ "9000"
    end

    test "no number the server has for a character, an account, a guild, or anything in the zone gets out" do
      # (each of them starts with 8080, and nothing else here does)
      [ann, bo, boss, wolf] = [80_801, 80_802, 80_803, 80_804]
      guild = %{id: 80_805, who: "guild-who-5", name: "Sample Guild"}

      story =
        Story.new(%{
          world_id: 382,
          kind: :instance,
          difficulty: 0,
          version: "1.2.15",
          names: Names
        })
        |> Story.know(%{
          80_806 => %{
            account_id: 80_807,
            who: "who-of-ann-1",
            name: "Ann",
            guild: guild,
            leader: true
          },
          80_808 => %{account_id: 80_809, name: "Bo Secret", guild: guild}
        })
        |> Story.tell([
          {:enter, 0, ann, 80_806, 1, 20},
          {:enter, 0, bo, 80_808, 4, 20},
          {:unit, 0, boss, 17_160, true},
          {:unit, 0, wolf, 500, false},
          hit(1, ann, wolf),
          hit(2, wolf, bo),
          hit(3, ann, boss),
          hit(4, boss, ann),
          {:health, 5, [{ann, 90}, {bo, 80}, {boss, 70}], [boss]},
          {:leave, 6, bo}
        ])
        |> Story.finish(10)

      events = events(story)

      assert Enum.uniq(for e <- events, do: e.e) |> Enum.sort() ==
               ~w(ability end guild health hit leave over player pull run unit)

      refute Jason.encode!(events) =~ "8080"
    end

    test "strangers are asked about once" do
      story = story()
      notes = [{:enter, 0, 3, 13, 2, 20}, {:enter, 0, 4, 13, 2, 20}, {:enter, 0, 5, nil, 2, 20}]
      assert Story.strangers(story, notes) == [13]
      assert Story.strangers(Story.know(story, %{13 => %{}}), notes) == []
    end

    test "saying no in the middle of a run: sent again without a name" do
      story = story() |> Story.know(%{11 => @ann_known}) |> Story.tell([hit(0, @ann, @wolf)])
      {_, story} = Story.take(story)
      assert [%{e: "player", id: "p1"} = ann] = Story.know(story, %{11 => %{}}).out
      refute Map.has_key?(ann, :who) or Map.has_key?(ann, :name) or Map.has_key?(ann, :guild)
      assert Story.know(story, %{11 => @ann_known}).out == []
    end

    test "at most 200 players, and the others' hits say nobody's name" do
      crowd = for n <- 3..230, do: {:enter, 0, 1_000 + n, 1_000 + n, 1, 50}

      story =
        story() |> Story.tell(crowd) |> Story.tell([hit(0, @ann, @boss), hit(1, 1_225, @boss, 5)])

      events = events(story)
      assert length(only(events, "player")) == 200
      refute Map.has_key?(List.last(events), :from)
    end
  end

  describe "a boss fight" do
    setup do
      story =
        story()
        |> Story.tell([{:health, 0, [{@ann, 100}, {@bo, 100}], []}, hit(1_000, @ann, @boss)])

      {:ok, story: story}
    end

    defp results(story),
      do: for(%{e: "over"} = e <- events(story), do: {e.t, e.fight, e.result, e.left})

    test "starts at the first hit either way, once", %{story: story} do
      assert [%{fight: 1, name: "Creature 17160", units: [unit], t: 0}] =
               events(Story.tell(story, [hit(2_000, @boss, @ann)])) |> only("pull")

      assert [%{boss: true, id: ^unit}] = only(events(story), "unit")

      assert [%{fight: 1}] =
               story() |> Story.tell([hit(5, @boss, @ann)]) |> events() |> only("pull")
    end

    test "a creature that is no boss makes no fight" do
      assert story() |> Story.tell([hit(5, @wolf, @ann)]) |> events() |> only("pull") == []
    end

    test "won when the boss falls or gives up: the last hit is still in it", %{story: story} do
      for how <- [:killed, :yielded] do
        events =
          story
          |> Story.tell([hit(9_000, @ann, @boss, 700), {:fell, 9_000, @boss, how}])
          |> events()

        assert ["hit", "over"] = events |> kinds() |> Enum.take(-2)
        assert %{result: "won", left: 0, t: 8_000} = List.last(events)
      end
    end

    test "wiped when the last one standing dies, with the health the boss had left", %{
      story: story
    } do
      story =
        Story.tell(story, [{:health, 2_000, [{@boss, 62}], [@boss]}, {:death, 3_000, @ann, @boss}])

      assert results(story) == []

      story =
        Story.tell(story, [{:health, 4_000, [{@boss, 41}], [@boss]}, {:death, 5_000, @bo, @boss}])

      assert results(story) == [{4_000, 1, "wiped", 41}]
      # A dead player's damage over time starts no new fight.
      story = Story.tell(story, [hit(5_500, @ann, @boss, 3)])
      assert length(only(events(story), "pull")) == 1
      # The next try is the next fight.
      story = Story.tell(story, [{:alive, 20_000, @ann}, hit(30_000, @ann, @boss)])
      assert [%{fight: 1}, %{fight: 2}] = only(events(story), "pull")
    end

    test "wiped also when the last one standing leaves after somebody died, and reset when all left alive",
         %{story: story} do
      assert [{_, 1, "wiped", _}] =
               story
               |> Story.tell([{:death, 3_000, @ann, @boss}, {:leave, 4_000, @bo}])
               |> results()

      assert [{_, 1, "reset", _}] =
               story |> Story.tell([{:leave, 3_000, @ann}, {:leave, 4_000, @bo}]) |> results()
    end

    test "reset three seconds after the boss left combat, with the health from before it healed",
         %{story: story} do
      story =
        Story.tell(story, [
          {:health, 2_000, [{@boss, 70}], [@boss]},
          {:health, 9_000, [{@boss, 100}], []}
        ])

      assert results(Story.tick(story, 11_999)) == []
      assert results(Story.tick(story, 12_000)) == [{11_000, 1, "reset", 70}]
      # Back in combat in time: the same fight.
      again = Story.tell(story, [{:health, 11_000, [{@boss, 69}], [@boss]}])
      assert results(Story.tick(again, 60_000)) == []
    end

    test "a boss that is never seen in combat is not reset at once, only after half a minute without a hit",
         %{story: story} do
      story =
        Story.tell(story, [
          {:health, 2_000, [{@boss, 90}], []},
          {:health, 3_000, [{@boss, 80}], []}
        ])

      assert results(Story.tick(story, 30_999)) == []
      assert [{_, 1, "reset", _}] = results(Story.tick(story, 31_000))
    end

    test "a council is won when all of it fell" do
      story =
        story()
        |> Story.tell([
          {:unit, 0, 110, 900, true},
          {:unit, 0, 111, 901, true},
          hit(1_000, @ann, 110)
        ])

      assert [%{name: "The Council", units: [_, _]}] = only(events(story), "pull")
      story = Story.tell(story, [{:fell, 2_000, 110, :killed}])
      assert results(story) == []
      assert [{_, 1, "won", 0}] = results(Story.tell(story, [{:fell, 3_000, 111, :killed}]))
    end

    test "two bosses that have nothing to do with each other are two fights", %{story: story} do
      story =
        Story.tell(story, [
          {:unit, 0, 120, 700, true},
          hit(2_000, @bo, 120),
          {:fell, 3_000, 120, :killed}
        ])

      assert [%{fight: 1}, %{fight: 2}] = only(events(story), "pull")
      assert results(story) == [{2_000, 2, "won", 0}]
    end

    test "a boss that stands again can be fought again", %{story: story} do
      story = Story.tell(story, [{:fell, 2_000, @boss, :killed}, hit(2_100, @ann, @boss, 1)])
      assert length(only(events(story), "pull")) == 1

      story =
        Story.tell(story, [{:health, 60_000, [{@boss, 100}], [@boss]}, hit(61_000, @ann, @boss)])

      assert length(only(events(story), "pull")) == 2
    end

    test "the end closes what is open, and nothing follows it", %{story: story} do
      story = Story.finish(story, 5_000)
      assert ["over", "end"] = events(story) |> kinds() |> Enum.take(-2)
      assert List.last(events(story)).finished == false
      assert Story.tell(story, [hit(6_000, @ann, @boss)]) == story
      assert Story.finish(story, 7_000) == story
    end

    test "finished: the instance was completed, or the world boss died", %{story: story} do
      assert List.last(
               story
               |> Story.tell([{:completed, 5_000}])
               |> Story.finish(6_000)
               |> events()
             ).finished

      refute List.last(
               story
               |> Story.tell([{:fell, 5_000, @boss, :killed}])
               |> Story.finish(6_000)
               |> events()
             ).finished

      boss =
        story(%{kind: :bosses, boss: 17_160})
        |> Story.tell([hit(0, @ann, @boss), {:fell, 5_000, @boss, :killed}])

      assert List.last(boss |> Story.finish(6_000) |> events()).finished
    end

    test "a death or a return that was lost shows in the health", %{story: story} do
      story =
        Story.tell(story, [
          {:health, 2_000, [{@ann, 0}], [@boss]},
          {:health, 3_000, [{@ann, 40}], [@boss]}
        ])

      assert ["death", "health", "alive", "health"] = events(story) |> kinds() |> Enum.take(-4)
    end
  end
end
