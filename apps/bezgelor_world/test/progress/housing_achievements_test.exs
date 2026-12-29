defmodule BezgelorWorld.Progress.HousingAchievementsTest do
  @moduledoc """
  The housing achievements as the client's rows give them (types 109, 111 to 114 and 140): what each stream event of
  housing counts for (`Progress.Feed`), and what the tracker's events complete (`Progress.Engine`). The way from play to
  these events is in `BezgelorWorld.Housing.AchievementsFlowTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Progress.{Achievements, Engine, Feed, Titles}

  @now ~U[2026-12-26 12:00:00Z]

  @neighbour 4887
  @plugs [4996, 4997, 4998]
  @withdrawn 4802
  @visitors [4803, 4968, 4969, 4970]
  @decor [4999, 5000, 5001, 5002]
  @cozy 4806
  @spacious 4971
  @kits 6826
  @hoarder 277

  defp engine do
    character = %{
      level: 14,
      race: 1,
      class: 1,
      faction_id: 166,
      active_path: 0,
      world_id: 1229,
      world_zone_id: 0
    }

    Engine.new(1, "Homeowner", character, %{
      achievements: [],
      titles: [],
      active_title: 0,
      reputations: %{}
    })
  end

  defp play(state \\ engine(), events),
    do:
      Enum.reduce(events, state, fn event, state -> elem(Engine.handle(state, event, @now), 0) end)

  defp done(state), do: Achievements.completed_ids(state.achievements)
  defp count(state, id), do: get_in(state.achievements.rows, [id, :data0]) || 0

  describe "plugs (type 111)" do
    test "the count is that of the different plugs placed: 1, 4 and 8" do
      state = play([{:housing_plugs, [25], 1}])
      assert done(state) == [4996]
      assert Enum.map(@plugs, &count(state, &1)) == [1, 1, 1]

      # The same plug again: as many different ones as before.
      state =
        play(state, [
          {:housing_plugs, [25], 1},
          {:housing_plugs, [28], 2},
          {:housing_plugs, [23], 3}
        ])

      assert done(state) == [4996]
      assert count(state, 4997) == 3

      assert done(play(state, [{:housing_plugs, [92], 4}])) == [4996, 4997]
      assert done(play(state, [{:housing_plugs, [92], 8}])) == @plugs
    end

    test "the row retail withdrew stays without a count" do
      state = play([{:housing_plugs, [25, 28, 23], 3}])
      refute Map.has_key?(state.achievements.rows, @withdrawn)
    end
  end

  describe "houses (type 114)" do
    test "a cozy house and a spacious one count for their own" do
      assert @cozy in done(play([{:housing_plugs, [80], 1}]))
      refute @spacious in done(play([{:housing_plugs, [80], 1}]))
      assert @spacious in done(play([{:housing_plugs, [86], 1}]))
      refute @cozy in done(play([{:housing_plugs, [86], 1}]))
      assert [@cozy, @spacious] -- done(play([{:housing_plugs, [80, 86], 2}])) == []
    end

    test "a plug of a side plot is no house" do
      assert done(play([{:housing_plugs, [25], 1}])) == [4996]
    end
  end

  test "visitors (type 112): as many as were there at once, not one visit after another" do
    state = play(List.duplicate({:housing_visitors, 24}, 3))
    assert done(state) == []
    assert Enum.map(@visitors, &count(state, &1)) == [24, 24, 24, 24]

    state = play(state, [{:housing_visitors, 25}, {:housing_visitors, 3}])
    assert done(state) == [4803]
    assert count(state, 4968) == 25
    assert done(play(state, [{:housing_visitors, 250}])) == @visitors
  end

  test "decor bought (type 113): 1, 25, 100 and 250, the last with its title" do
    state = play([{:housing_decor_bought, 1}])
    assert done(state) == [4999]
    state = play(state, List.duplicate({:housing_decor_bought, 1}, 24))
    assert done(state) == [4999, 5000]
    refute Titles.owned?(state.titles, @hoarder)
    state = play(state, [{:housing_decor_bought, 225}])
    assert done(state) == @decor
    assert Titles.owned?(state.titles, @hoarder)
  end

  test "a neighbour (type 109)" do
    assert done(play([{:housing_neighbour}])) == [@neighbour]
  end

  test "the premium FABkits (type 140): each by its kit, or by its plug where that was placed" do
    # The kits of the Lopp Treasure Paradise, the Marauder Cove, the Geyser Gully and the Pumera Matriarch Den.
    kits = for item <- [74_929, 74_932, 74_933, 74_934], do: {:item_acquired, item}
    assert @kits in done(play(kits))
    refute @kits in done(play(tl(kits)))
    refute @kits in done(play(tl(kits) ++ tl(kits)))
    assert @kits in done(play(tl(kits) ++ [{:housing_plugs, [535], 1}]))
  end

  describe "what the stream's events count for (Progress.Feed)" do
    @placed %{residence_id: 9, plug_item_id: 25, plot: 2, facing: 2, different: 3}

    test "a plug the owner placed, not one a chat command put there nor the empty house plot" do
      by_owner = Map.merge(@placed, %{source: :owner, character_id: 7})
      assert Feed.translate(:housing_plug_placed, by_owner) == [{7, {:housing_plugs, [25], 3}}]
      assert Feed.translate(:housing_plug_placed, %{by_owner | source: :gm}) == []
      assert Feed.translate(:housing_plug_placed, Map.put(@placed, :source, :empty)) == []
    end

    test "a neighbour counts for both" do
      added = %{
        character_id: 7,
        residence_id: 9,
        neighbour_character_id: 8,
        participant_character_ids: [8]
      }

      assert Enum.sort(Feed.translate(:housing_neighbour_added, added)) ==
               [{7, {:housing_neighbour}}, {8, {:housing_neighbour}}]
    end

    test "visitors count for the residence's owner" do
      entered = %{
        character_id: 8,
        residence_id: 9,
        relation: :visitor,
        owner_character_id: 7,
        visitors: 2
      }

      assert Feed.translate(:housing_entered, entered) == [{7, {:housing_visitors, 2}}]

      assert Feed.translate(:housing_entered, %{
               entered
               | character_id: 7,
                 relation: :owner,
                 visitors: 0
             }) == []
    end

    test "decor counts when the owner paid the housing vendor for it" do
      bought = %{
        character_id: 7,
        residence_id: 9,
        decor_info_id: 4,
        count: 1,
        source: :vendor,
        paid: true,
        relation: :owner
      }

      assert Feed.translate(:housing_decor_acquired, bought) == [{7, {:housing_decor_bought, 1}}]
      assert Feed.translate(:housing_decor_acquired, %{bought | paid: false}) == []
      assert Feed.translate(:housing_decor_acquired, %{bought | relation: :roommate}) == []

      for source <- [:item, :gm, :admin],
          do: assert(Feed.translate(:housing_decor_acquired, %{bought | source: source}) == [])
    end
  end
end
