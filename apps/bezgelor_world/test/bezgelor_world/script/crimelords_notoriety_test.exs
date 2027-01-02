defmodule BezgelorWorld.Script.CrimelordsNotorietyTest do
  @moduledoc "Crimelords of Whitevale: what the Blood Scions' notoriety and the gangs' loyalty come to (`CrimelordsOfWhitevale.Notoriety`)."
  use ExUnit.Case, async: true

  alias BezgelorData.Instances
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale.Notoriety

  defp adv, do: Instances.for_world(1323)["adventure"]
  defp play(events), do: Enum.reduce(events, Notoriety.new(), &Notoriety.won(&2, adv(), &1))

  test "six won rounds, an interlude and the Null Point's defence are a full bar" do
    rounds = [291, 350, 111, 298, 292, 293]
    assert Notoriety.window(play(rounds), adv()) == [84, 0, 2, 0]
    assert play(rounds ++ [308]).score == 88
    assert play(rounds ++ [308, 151]).score == 100
    # and never more: the client's bar ends there
    assert play(rounds ++ [308, 309, 313, 151]).score == 100
    # the intro and the finale give nothing
    assert play([109, 368]).score == 0
  end

  test "the Sons of Ravok add to a War in the Streets, the Geargrinders to a Criminal Enterprise, once they are allied" do
    gain = fn allies, event -> play(allies ++ [event]).score - play(allies).score end
    plain = gain.([], 281)
    assert gain.([], 111) == plain

    assert gain.([300], 281) > plain
    assert gain.([300], 111) == plain
    assert gain.([338], 111) > plain
    assert gain.([338], 281) == plain
    # the Rollers help in the fights, not with the name
    assert gain.([350], 281) == plain and gain.([350], 111) == plain
  end

  test "a gang's marks are its events that were won: three at most, in the order of the client's window" do
    assert Notoriety.window(play([300, 301, 302]), adv()) |> tl() == [3, 0, 0]
    assert Notoriety.window(play([350]), adv()) |> tl() == [0, 1, 0]
    assert Notoriety.window(play([338, 339]), adv()) |> tl() == [0, 0, 2]
    # an event counts once
    assert Notoriety.window(play([338, 338]), adv()) |> tl() == [0, 0, 1]
    for {gang, events} <- adv()["alliances"], do: assert(length(events) == 3, gang)
  end

  test "a loss takes some of it, never more than there is" do
    s = play([291])
    assert Notoriety.lost(s, 3).score == s.score - 3
    assert Notoriety.lost(s, 50).score == 0
    assert Notoriety.lost(Notoriety.new(), 3).score == 0
  end
end
