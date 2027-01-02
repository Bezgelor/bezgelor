defmodule BezgelorWorld.Loot.DecorPayoutsTest do
  @moduledoc """
  The zone's own reward path pays the housing decor of `BezgelorWorld.Loot.DecorFinds`: a finished challenge
  (`Zone.PlayerChallenges`) and a finished public event (`Zone.PublicEvents`), each driven by its zone functions
  with the zone's effects collected.
  """
  # (one test changes the loot setting of the whole server)
  use ExUnit.Case, async: false

  alias BezgelorCore.Entity
  alias BezgelorData.{DecorSources, PublicEvents}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.PlayerChallenges
  alias BezgelorWorld.Zone.PublicEvents, as: ZoneEvents

  @guid 0x2000_0001

  # A challenge of a housing plug with recorded items (Gold Grab's neighbours), and the event and world of an
  # expedition of the group finder (Infestation).
  @challenge 631
  # The Price of Clean Energy, a plug's challenge with three medals and no recorded items.
  @three_medals 1114
  @infestation {95, 1232}
  @crimelords {146, 1323}

  defp zone(world_id) do
    %{
      zone_id: world_id,
      instance_id: 1,
      zone_data: %{},
      spatial_grid: nil,
      player_challenges: %{},
      player_info: %{
        @guid => %{character_id: nil, connection: self(), character: %{id: nil, class: 1}}
      },
      entities: %{
        @guid => %Entity{
          guid: @guid,
          type: :player,
          name: "Finisher",
          level: 50,
          position: {0.0, 0.0, 0.0}
        }
      }
    }
  end

  # Runs `fun` with an effect that keeps what the zone would do, and gives the items it rewards.
  defp rewarded(fun) do
    me = self()

    fun.(fn state, effect ->
      send(me, {:effect, effect})
      state
    end)

    for {:reward, @guid, actions} <- effects([]), {:item, item_id, 1} <- actions, do: item_id
  end

  defp effects(got) do
    receive do
      {:effect, effect} -> effects([effect | got])
    after
      0 -> Enum.reverse(got)
    end
  end

  test "a finished challenge pays one of its recorded items" do
    assert [_] = Enum.filter(finish_challenge(), &(&1 in DecorSources.challenge(@challenge).items))
  end

  test "with the decor setting at 0 neither a challenge nor an adventure gives any" do
    Application.put_env(:bezgelor_world, :loot, %{decor: 0})
    on_exit(fn -> Application.delete_env(:bezgelor_world, :loot) end)

    assert Enum.filter(finish_challenge(), &(&1 in DecorSources.challenge(@challenge).items)) == []

    # (at 1.0, 30 runs without one come once in 10^9)
    decor = Enum.map(DecorSources.event(146).items, &elem(&1, 0))
    runs = for _ <- 1..30, do: finish(@crimelords)
    assert Enum.filter(List.flatten(runs), &(&1 in decor)) == []
  end

  test "a run to gold pays its decor once" do
    assert [_, _, _] = Challenge.info(@three_medals).tiers
    decor = DecorSources.home_challenge_items()
    assert [_] = Enum.filter(finish_challenge(@three_medals), &(&1 in decor))
  end

  defp finish_challenge(id \\ @challenge) do
    {unlocked, _} = Challenge.unlock(%Challenge{}, id, 0)
    player = %{challenges: unlocked, character_id: nil, zones: []}
    state = %{zone(1229) | player_challenges: %{@guid => player}}

    rewarded(fn effect ->
      {state, :ok} = PlayerChallenges.gm(state, @guid, :activate, id, effect)
      PlayerChallenges.gm(state, @guid, :advance, id, 1_000_000, effect)
    end)
  end

  test "a finished expedition pays its supplies" do
    assert [_] = Enum.filter(finish(@infestation), &(&1 in [55_396, 55_397, 55_398]))
  end

  test "a finished adventure pays the decor of its end chest, about as often as recorded, and no supplies" do
    decor = Enum.map(DecorSources.event(146).items, &elem(&1, 0))
    runs = for _ <- 1..60, do: finish(@crimelords)

    # (0.53 for each run: none in 60 comes once in 10^19)
    assert Enum.any?(runs, fn items -> Enum.any?(items, &(&1 in decor)) end)
    refute Enum.any?(List.flatten(runs), &(&1 in [55_396, 55_397, 55_398]))
  end

  defp finish({event, world_id}) do
    assert %{world_id: ^world_id} = PublicEvents.template(event)

    rewarded(fn effect ->
      {state, :ok} =
        ZoneEvents.start(ZoneEvents.zone_loaded(zone(world_id)), event, :script, effect)

      ZoneEvents.stop(state, event, :success, effect)
    end)
  end
end
