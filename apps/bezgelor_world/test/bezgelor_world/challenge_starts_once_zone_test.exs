defmodule BezgelorWorld.ChallengeStartsOnceZoneTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script, name: "OnceSpawner"

  @impl true
  def on_signal(:spawn, {creature_id, at}, _ctx), do: [{:spawn, creature_id, at, %{tag: :test}}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.ChallengeStartsOnceZoneTest do
  @moduledoc """
  GitHub #4306, the player's own way: a kill starts the challenge, the player gives it up, leaves, comes back and kills
  again. Nothing starts until they ask for it (`BezgelorWorld.Challenge.tried?/2`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorWorld.Challenge

  @moduletag :database

  # "Pummel the Pumera": starts on the first kill.
  @pumera 178
  @at {3.0, 0.0, 3.0}

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    {_account, character} = account_with_character(%{class: 1, level: 50})

    zone =
      start_zone(scripts: [{:map, :all, BezgelorWorld.ChallengeStartsOnceZoneTest.Spawner, nil}])

    %{zone: zone, character: character}
  end

  defp comes(zone, character) do
    enter(zone, connection(),
      id: character.id,
      login: false,
      health: 10_000_000,
      character: [level: 50]
    )
  end

  defp kills_a_pumera(zone, player) do
    creature =
      Enum.find(1..80_000, &(Challenge.info(@pumera).target in Challenge.creature_groups(&1)))

    before = for c <- creatures_of(zone, creature, @at), do: c.entity.guid
    :ok = trigger(zone, "OnceSpawner", :on_signal, [:spawn, {creature, @at}])
    [guid] = for(c <- creatures_of(zone, creature, @at), do: c.entity.guid) -- before
    {:ok, :killed, _} = damage(zone, guid, player, 2_000_000_000)
  end

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges
  defp runs?(zone, player), do: Challenge.active?(challenges(zone, player), @pumera)

  test "given up once, a kill starts it no more, also after coming back; the log does", %{
    zone: zone,
    character: character
  } do
    player = comes(zone, character)
    :ok = activity(zone, {:challenge, player, :unlock, @pumera, 1})
    kills_a_pumera(zone, player)
    assert eventually(fn -> runs?(zone, player) end, 3_000), "the first kill starts it"

    choose = fn player, choice ->
      Instance.activity(
        zone,
        player,
        {:challenge, %{challenge_id: @pumera, choice: choice, data: 0}}
      )
    end

    choose.(player, :abandon)
    assert eventually(fn -> not runs?(zone, player) end, 3_000)
    kills_a_pumera(zone, player)
    refute runs?(zone, player)

    # Leaves once it is kept, and comes back: the records are read anew.
    assert eventually(
             fn ->
               match?(
                 %{@pumera => %{dismissed_at: %DateTime{}}},
                 BezgelorDb.Challenges.load(character.id)
               )
             end,
             5_000
           )

    Instance.leave(zone, player)
    player = comes(zone, character)
    assert eventually(fn -> Challenge.tried?(challenges(zone, player), @pumera) end, 3_000)
    kills_a_pumera(zone, player)
    refute runs?(zone, player)

    choose.(player, :activate)
    assert eventually(fn -> runs?(zone, player) end, 3_000), "the log starts it"
    assert script_errors(zone) == []
  end
end
