defmodule BezgelorWorld.CreatureAmbientEmotesTest do
  @moduledoc "Which creatures may play an ambient emote (`Zone.Creatures.may_emote?/2`)."
  use ExUnit.Case, async: true

  alias BezgelorData.AmbientEmotes
  alias BezgelorWorld.Zone.Creatures

  test "the data loads" do
    assert %{gap_ms: gap, emotes: [{_, _} | _]} = AmbientEmotes.get(9570)
    assert gap > 0
    assert AmbientEmotes.get(1) == nil
  end

  test "not a scripted, busy or crowd-controlled unit" do
    plain = %{entity: %{creature_id: 1}}
    assert Creatures.may_emote?(plain, 0)
    refute Creatures.may_emote?(Map.put(plain, :script_flags, %{}), 0)
    assert Creatures.may_emote?(Map.put(plain, :script_flags, %{ambient_emotes: true}), 0)
    refute Creatures.may_emote?(Map.put(plain, :busy, true), 0)

    stunned = Map.put(plain, :auras, %{1 => %{cc_state: 0, expires_at: nil}})
    refute Creatures.may_emote?(stunned, 0)
  end
end
