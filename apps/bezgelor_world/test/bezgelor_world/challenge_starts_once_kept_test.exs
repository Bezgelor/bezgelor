defmodule BezgelorWorld.ChallengeStartsOnceKeptTest do
  @moduledoc """
  GitHub #4306: that a character has tried a challenge outlives the session, also when the run was given up
  (`Challenge.tried?/2`; finished and failed runs were always kept).
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorDb.Challenges
  alias BezgelorWorld.Challenge

  @moduletag :database

  # "Pummel the Pumera": starts on the first kill.
  @pumera 178

  setup do
    {:ok, _} = Application.ensure_all_started(:bezgelor_data)
    {_account, character} = account_with_character()
    {s, out} = Challenge.unlock(%Challenge{}, @pumera, 0)
    keep(character, out)
    {s, _} = Challenge.activate(s, @pumera, 0, %{force: true})
    %{character: character, running: s}
  end

  # What the zone keeps of it.
  defp keep(character, out) do
    for {:save, id, attrs} <- out,
        do: assert({:ok, _} = Challenges.upsert(character.id, id, attrs))
  end

  defp after_login(character), do: character.id |> Challenges.load() |> Challenge.load()

  defp kill do
    creature =
      Enum.find(1..80_000, &(Challenge.info(@pumera).target in Challenge.creature_groups(&1)))

    {:kill, creature, Challenge.creature_groups(creature)}
  end

  test "a run given up: the next login's kills start nothing, the log does", %{
    character: character,
    running: s
  } do
    {_s, out} = Challenge.abandon(s, @pumera, 1_000)
    keep(character, out)

    s = after_login(character)
    assert Challenge.tried?(s, @pumera)
    assert {^s, []} = Challenge.event(s, kill(), 2_000, %{})
    {s, _} = Challenge.activate(s, @pumera, 3_000, %{})
    assert Challenge.active?(s, @pumera)
  end

  test "a failed run", %{character: character, running: s} do
    {_s, out} = Challenge.tick(s, Challenge.duration_ms(@pumera) + 1, %{})
    keep(character, out)
    assert Challenge.tried?(after_login(character), @pumera)
  end

  test "a run that the logout ended is no try", %{character: character, running: s} do
    _ = Challenge.drop_active(s)
    s = after_login(character)
    refute Challenge.tried?(s, @pumera)
    {s, _} = Challenge.event(s, kill(), 2_000, %{})
    assert Challenge.active?(s, @pumera)
  end
end
