defmodule BezgelorWorld.Script.ElementalHospitalTest.Waves do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:wave, creature_id, _ctx), do: [{:spawn, creature_id, {-24_991.9, -957.2, -11_038.6}, tag: :wave, level: 50, faction: 1322}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.ElementalHospitalTest do
  @moduledoc """
  The Escaped Patient of the Ultimate Protogames' Elemental Hospital in a real zone, with the client oracle on every packet: an intern
  comes with one of the first four waves and runs until they are killed or a minute is over. What the challenge makes of it is in
  `ultimate_protogames_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.ElementalHospitalTest.Waves
  alias BezgelorWorld.Scripts.UltimateProtogames.ElementalHospital

  @intern 67_452
  @hall {-24_991.9, -957.2, -11_050.0}

  setup do
    zone = start_zone(scripts: [{:map, :all, Waves, nil}, {:map, :all, ElementalHospital, nil}])
    player = enter(zone, connection(), position: {-24_985.9, -957.2, -11_038.6}, character: [level: 50])
    %{zone: zone, player: player}
  end

  defp interns(zone), do: for(c <- creatures_of(zone, @intern, @hall, 60.0), c.ai.state != :dead, do: c.entity)
  defp wave(zone, creature), do: Instance.scripts(zone, {:signal_maps, :wave, creature})
  defp stopped?(zone), do: Enum.any?(actions(zone), &match?({_, {:signal, :map, "mechanic", %{"event" => "intern_stopped"}}}, &1))
  defp panels(zone), do: for({_, {:packet, :players, %{text_id: id}}} <- actions(zone), do: id)

  # Bring the waves until the one the intern comes with.
  defp let_out(zone) do
    drawn = script_state(zone, "ElementalHospital").wave

    for %{"creature" => id} <- ElementalHospital.intern()["waves"], id != drawn["creature"], do: wave(zone, id)
    Process.sleep(200)
    assert interns(zone) == [], "not with the other waves"

    wave(zone, drawn["creature"])
    assert eventually(fn -> interns(zone) != [] end, 3_000), inspect(script_errors(zone), limit: 3)
    drawn
  end

  test "one intern comes with the drawn wave, with the text of its element, and runs on through the hits", %{zone: zone, player: player} do
    drawn = let_out(zone)
    assert panels(zone) == [drawn["text"]]
    await_packet(:server_story_panel_custom_show)

    # the same creatures come again with the fifth wave: no second intern
    wave(zone, drawn["creature"])
    Process.sleep(200)
    assert [intern] = interns(zone)

    {:ok, :damaged, _} = damage(zone, intern.guid, player, 1)
    at = intern.position
    assert eventually(fn -> match?([%{position: now}] when now != at, interns(zone)) end, 5_000), "still on the run"
    refute stopped?(zone)
  end

  test "killed in time, the intern is stopped and does not escape after all", %{zone: zone, player: player} do
    let_out(zone)
    [intern] = interns(zone)
    assert {:ok, :killed, _} = damage(zone, intern.guid, player, 1_000_000_000)
    assert eventually(fn -> stopped?(zone) end, 3_000), inspect(script_errors(zone), limit: 3)
    assert_action(zone, {:cancel_timer, :escaped})
  end

  test "after a minute the intern is gone, and was not stopped", %{zone: zone} do
    let_out(zone)
    assert_action(zone, {:timer, :escaped, 60_000})
    trigger(zone, "ElementalHospital", :on_timer, [:escaped, nil])
    assert eventually(fn -> interns(zone) == [] end, 3_000)
    assert List.last(panels(zone)) == ElementalHospital.intern()["escaped_text"]
    refute stopped?(zone)
  end
end
