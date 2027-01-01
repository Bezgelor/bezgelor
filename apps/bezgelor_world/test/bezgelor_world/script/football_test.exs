defmodule BezgelorWorld.Scripts.UltimateProtogames.FootballTest do
  @moduledoc "The Protostar Intern of Hut-Hut's football: passes, catches, drops and points, without a zone. Issue #247."
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Scripts.UltimateProtogames.Football

  # The field of the room: Hut-Hut's place in the middle, the end zone at the far end (WorldLocation2 45855 and 45856).
  @middle [-12_503.82, -788.21, -6876.03]
  @goal [-12_585.15, -788.21, -6887.2]

  defp field, do: Football.field(@middle, @goal)
  defp ahead(metres), do: Football.ahead(field(), metres)

  # The yaw that looks up the field.
  defp up_field do
    {x1, _, z1} = ahead(0)
    {x2, _, z2} = ahead(1)
    BezgelorCore.Telegraph.angle_to({x1, 0.0, z1}, {x2, 0.0, z2})
  end

  defp held(guid, at), do: %{Football.extra(at, 0, nil) | kind: :play, where: {:held, guid}, at: at}

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  # Looks every 250 ms from `from` to `to`; the first thing that happens.
  defp watch(ball, players, from, to) do
    Enum.reduce_while(from..to//250, {ball, nil}, fn now, {ball, _} ->
      case Football.look(ball, field(), players, now) do
        {ball, nil} -> {:cont, {ball, nil}}
        {ball, what} -> {:halt, {ball, what}}
      end
    end)
  end

  test "the end zone is the one at the far end, 35 m deep and 100 m wide" do
    for {metres, there?} <- [{0, false}, {60, false}, {68, true}, {82, true}, {98, true}, {102, false}, {-82, false}], do: assert(Football.end_zone?(field(), ahead(metres)) == there?, "#{metres} m")
  end

  test "a fumble: it comes down 15 to 20 m off, and is free 1.5 s later for who stands there" do
    ball = Football.fumble(field(), ahead(0), 1.0, 18.0, 0)
    {to, speed} = Football.flies_to(ball)
    assert_in_delta flat(ahead(0), to), 18.0, 0.01
    assert_in_delta speed, 9.0, 0.01

    # Nobody takes it out of the air, and it was Hut-Hut who lost it.
    {ball, :down} = watch(ball, %{7 => to}, 0, 5_000)
    refute ball.dropped?
    assert {ball, nil} = Football.look(ball, field(), %{7 => to}, 3_250)
    assert {%{where: {:held, 7}}, {:taken, 7}} = Football.look(ball, field(), %{7 => to}, 3_500)
  end

  test "a pass is caught by the one in its way, not by the one who threw it" do
    ball = held(1, ahead(20)) |> Football.pass(field(), ahead(20), up_field(), 0)
    {to, _} = Football.flies_to(ball)
    assert flat(to, ahead(60)) < 0.5

    assert {%{where: {:held, 2}, dropped?: false}, {:taken, 2}} = watch(ball, %{1 => ahead(20), 2 => ahead(45)}, 0, 4_000)
  end

  test "a pass nobody catches lies on the field, and that is a fumble" do
    ball = held(1, ahead(20)) |> Football.pass(field(), ahead(20), up_field(), 0)
    assert {%{dropped?: true, where: {:lies, 3_000}} = ball, :down} = watch(ball, %{1 => ahead(20)}, 0, 4_000)
    assert flat(ball.at, ahead(60)) < 0.5
  end

  test "a pass does not leave the field" do
    ball = held(1, ahead(80)) |> Football.pass(field(), ahead(80), up_field(), 0)
    {to, _} = Football.flies_to(ball)
    assert flat(to, ahead(92)) < 0.1
  end

  test "who holds it in the end zone scores; a holder who falls or leaves drops it where they were" do
    assert {_, nil} = Football.look(held(1, ahead(60)), field(), %{1 => ahead(60)}, 100)
    assert {_, :scored} = Football.look(held(1, ahead(70)), field(), %{1 => ahead(70)}, 100)
    assert {%{dropped?: true, where: {:lies, 100}, at: at}, :down} = Football.look(held(1, ahead(60)), field(), %{2 => ahead(0)}, 100)
    assert flat(at, ahead(60)) < 0.01
  end

  test "an extra point has its time" do
    ball = Football.extra(ahead(-36), 0, 45_000)
    assert {_, nil} = Football.look(ball, field(), %{}, 44_750)
    assert {_, :over} = Football.look(ball, field(), %{1 => ahead(-36)}, 45_000)
  end

  test "three passes bring it from Hut-Hut's half into the end zone" do
    players = %{1 => ahead(-36), 2 => ahead(0), 3 => ahead(36), 4 => ahead(70)}

    {ball, now} =
      Enum.reduce(1..3, {held(1, ahead(-36)), 0}, fn guid, {ball, now} ->
        assert ball.where == {:held, guid}
        {ball, {:taken, _}} = ball |> Football.pass(field(), players[guid], up_field(), now) |> watch(players, now, now + 4_000)
        {ball, now + 4_000}
      end)

    assert {%{dropped?: false}, :scored} = Football.look(ball, field(), players, now)
  end
end
