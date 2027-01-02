defmodule BezgelorWorld.Spell.FlakCannonChannelTest do
  @moduledoc """
  Flak Cannon runs one channel at a time (#1568, #1506).

  The pressed spell (Spell4Base 25623, tier 1 = Spell4 41426) is an instant Normal cast whose only
  row is a Proxy of its channel, 41090 (Spell4Base 25293, Channeled: 2500 ms, a pulse every
  500 ms). The press has a 1250 ms global cooldown, half the channel. A held key's repeat waited
  only for the held spell's own cast bar (`Caster.held_repeat_waits?/3`, `check_not_casting/5`),
  and the press's bar is over at once; and a repeat does not end a channel (`end_channels/5`). So
  a held Flak Cannon key started a second channel every 1250 ms beside the one still pulsing.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster

  @flak_base 25_623
  @flak 41_426
  @flak_channel 41_090

  @unit %{
    guid: 0x2000_0001,
    type: :player,
    class: 2,
    entity_type: 20,
    position: {100.0, 0.0, 100.0},
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 6,
    health: 300,
    max_health: 300,
    properties: %{}
  }

  # A press of Flak Cannon at `now`, its instant execution run as the zone runs it.
  defp press(caster, now, extra \\ %{}) do
    request = Map.merge(%{spell4_base_id: @flak_base, tier: 1}, extra)
    {caster, actions} = Caster.cast(caster, request, @unit, now)
    [id] = for {:schedule, _delay, id} <- actions, do: id
    assert caster.pending[id].spell4.id == @flak
    {caster, go} = Caster.execute(caster, id, @unit, now, %{})
    {caster, actions ++ go}
  end

  defp channels(caster),
    do: for({id, %{spell4: %{id: @flak_channel}}} <- caster.pending, do: id)

  test "a press starts the channel through its proxy" do
    {caster, _actions} = press(Caster.new(), 0)
    assert [_one] = channels(caster)
  end

  test "a held key's repeat waits while the channel its press started still runs" do
    {caster, _actions} = press(Caster.new(), 0)

    # Past the press's 1250 ms global cooldown, with half the channel to go.
    assert Caster.held_repeat_waits?(caster, @flak_base, 1_300)
    assert Caster.held_repeat_waits?(caster, @flak_base, 2_400)
    # The channel's time is up: the key is pressed again.
    refute Caster.held_repeat_waits?(caster, @flak_base, 2_500)
  end

  test "a channel some other ability's press started does not hold the key back" do
    {caster, _actions} = press(Caster.new(), 0)
    refute Caster.held_repeat_waits?(caster, 18_309, 1_300)
  end

  test "a player's own press while the channel runs replaces it: one channel" do
    {caster, _actions} = press(Caster.new(), 0)
    [first] = channels(caster)

    {caster, actions} = press(caster, 1_300)

    assert List.keymember?(actions, :server_spell_interrupted1, 1)
    assert [second] = channels(caster)
    assert second != first
  end

  # The Engineer's default attack (Heavy Shot 40510) casts Flak Cannon when it is on the action set. The press's
  # global cooldown, 1250 ms, was all a click waited for, so a held button had two channels pulsing at once.
  describe "the default attack" do
    @heavy_shot 40_510

    # Heavy Shot casts the builder that is on the Limited Action Set.
    @engineer Map.merge(@unit, %{action_set: [@flak_base], abilities: [@flak_base]})

    # Cast (or wake a waiting click) at `now` and run what is due at once: the attack, and the press it casts.
    defp click(caster, now),
      do: Caster.cast(caster, %{spell4_id: @heavy_shot}, @engineer, now) |> run_due(now)

    defp wake(caster, now), do: Caster.cast_queued(caster, 2, @engineer, now) |> run_due(now)

    defp run_due({caster, actions}, now) do
      ids = for {:schedule, 0, id} <- actions, not channel?(caster, id), do: id

      Enum.reduce(ids, {caster, actions}, fn id, {caster, all} ->
        {caster, more} = caster |> Caster.execute(id, @engineer, now, %{}) |> run_due(now)
        {caster, all ++ more}
      end)
    end

    defp channel?(caster, id), do: match?(%{spell4: %{id: @flak_channel}}, caster.pending[id])

    test "a click casts Flak Cannon's channel" do
      {caster, _actions} = click(Caster.new(), 0)
      assert [_one] = channels(caster)
    end

    test "a click while a click's channel runs waits for its end: one channel" do
      {caster, _actions} = click(Caster.new(), 0)
      [first] = channels(caster)

      # Past the press's global cooldown, with half the channel to go.
      {caster, actions} = click(caster, 1_300)
      assert actions == [{:schedule_queued, 1_200, 2}]
      assert channels(caster) == [first]

      # At the channel's end the waiting click casts the next one.
      {caster, _actions} = wake(caster, 2_500)
      assert Enum.max(channels(caster)) > first
    end

    test "a click while the key's channel runs waits for its end too" do
      {caster, _actions} = press(Caster.new(), 0)
      {caster, actions} = click(caster, 1_300)
      assert actions == [{:schedule_queued, 1_200, 2}]
      assert [_one] = channels(caster)
    end

    test "a held key's repeat waits while the channel a click started still runs" do
      {caster, _actions} = click(Caster.new(), 0)
      assert Caster.held_repeat_waits?(caster, @flak_base, 1_300)
      refute Caster.held_repeat_waits?(caster, 18_309, 1_300)
      refute Caster.held_repeat_waits?(caster, @flak_base, 2_500)
    end

    test "after a channel that was cut short a click waits for the global cooldown only" do
      {caster, _actions} = click(Caster.new(), 0)
      {caster, _} = Caster.interrupt(caster, Caster.cast_results().spell_cancelled, @unit.guid)
      assert channels(caster) == []

      {caster, _actions} = click(caster, 1_300)
      assert [_one] = channels(caster)
    end
  end
end
