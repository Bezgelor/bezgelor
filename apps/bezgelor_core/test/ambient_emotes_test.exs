defmodule BezgelorCore.AmbientEmotesTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCore.AmbientEmotes

  defp always(x), do: fn -> x end

  test "the first emote is drawn within the first gap, not played at once" do
    assert {:wait, at} = AmbientEmotes.step(nil, 4_000, 10_000, always(0.5))
    assert at > 10_000 and at <= 14_001
  end

  test "waits until its time, then plays and schedules 75-125 % of the gap" do
    assert AmbientEmotes.step(12_000, 4_000, 11_000) == {:wait, 12_000}
    assert AmbientEmotes.step(12_000, 4_000, 12_000, always(0.0)) == {:play, 15_000}
    assert AmbientEmotes.step(12_000, 4_000, 12_500, always(0.999)) == {:play, 17_498}
  end

  test "a time overdue by more than a gap is drawn again, not played" do
    assert {:wait, at} = AmbientEmotes.step(12_000, 4_000, 60_000, always(0.25))
    assert at > 60_000
  end

  test "picks by weight" do
    entry = %{gap_ms: 1, emotes: [{35, 3}, {50, 1}]}
    assert AmbientEmotes.pick(entry, always(0.0)) == 35
    assert AmbientEmotes.pick(entry, always(0.74)) == 35
    assert AmbientEmotes.pick(entry, always(0.76)) == 50
  end

  test "talk is an entry that is mostly talk, gestures and laughter" do
    assert AmbientEmotes.talks?(%{gap_ms: 1, emotes: [{75, 2}, {113, 1}, {40, 2}]})
    refute AmbientEmotes.talks?(%{gap_ms: 1, emotes: [{75, 1}, {113, 1}, {40, 2}]})
  end

  test "who opens doesn't nod, who answers doesn't begin to talk, and a laugh is either's" do
    entry = %{gap_ms: 8_000, within: 80, emotes: [{75, 5}, {118, 2}, {113, 1}, {124, 1}]}
    assert AmbientEmotes.part(entry, :opens) == %{entry | emotes: [{75, 5}, {113, 1}, {124, 1}]}
    assert AmbientEmotes.part(entry, :answers) == %{entry | emotes: [{118, 2}, {113, 1}]}
    # Somebody who only ever talks answers with talk.
    talker = %{entry | emotes: [{75, 100}]}
    assert AmbientEmotes.part(talker, :answers) == talker
  end

  test "an answer comes as the gesture ends, and either of the two may open the next exchange" do
    assert AmbientEmotes.exchange(8_000, 1_000, always(0.0)) == {4_000, 7_000, 10_000}
    assert AmbientEmotes.exchange(8_000, 1_000, always(0.5)) == {4_000, 12_000, 9_000}
    # A short gap: the gesture is over sooner, and the answer comes sooner.
    assert {3_000, _, _} = AmbientEmotes.exchange(4_000, 1_000, always(0.5))
  end

  test "a played emote is held 3 s at most, and under half a short gap" do
    assert AmbientEmotes.hold_ms(19_486) == 3_000
    assert AmbientEmotes.hold_ms(6_000) == 3_000
    assert AmbientEmotes.hold_ms(3_001) == 1_500
    assert AmbientEmotes.hold_ms(1) == 1
  end

  test "who eats or drinks stays seated, and sits between the two" do
    table = %{gap_ms: 6_000, emotes: [{381, 5}, {37, 5}, {380, 5}, {75, 1}]}
    for emote <- [381, 380, 37], do: assert(AmbientEmotes.stays_seated?(table, emote))
    refute AmbientEmotes.stays_seated?(table, 75)
    # A wolf that sits down now and then.
    refute AmbientEmotes.stays_seated?(%{gap_ms: 30_000, emotes: [{37, 9}, {66, 3}]}, 37)
  end

  test "what somebody does standing has no drink in it" do
    entry = %{gap_ms: 8_000, within: 80, emotes: [{381, 74}, {75, 19}, {113, 7}]}
    assert AmbientEmotes.standing(entry) == %{entry | emotes: [{75, 19}, {113, 7}]}
    assert AmbientEmotes.standing(%{entry | emotes: [{381, 100}]}) == nil
  end
end
