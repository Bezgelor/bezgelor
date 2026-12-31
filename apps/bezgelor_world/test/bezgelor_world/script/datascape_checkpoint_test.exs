defmodule BezgelorWorld.Script.DatascapeCheckpointTest do
  use ExUnit.Case, async: false

  @moduletag :no_client_data
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Datascape, as: Raid

  @hub {492.36, -198.86, -178.4}

  defp ctx(run), do: %Context{zone: {1333, 0}, now: 100, state: run}

  defp load(done \\ []) do
    {_, run} = Raid.on_load(%{ctx(nil) | z: %{zone_data: %{instance: %{defeated: done}}}})
    run
  end

  defp signal(run, boss, name \\ :boss_engaged) do
    {_, run} = Raid.on_signal(name, %{boss: boss}, ctx(run))
    run
  end

  defp kill(run, id) do
    {_, run} = Raid.on_unit_death(%{type: :creature, creature_id: id}, nil, ctx(run))
    run
  end

  defp position(run) do
    assert {:ok, %{world_id: 1333, position: pos, rotation: {_, pitch, roll}}, label} =
             Raid.checkpoint(run)

    assert {pitch, roll} == {0.0, 0.0}
    assert is_binary(label)
    pos
  end

  test "the raid earns its route independently of console cycling and retains it on evade" do
    refute Raid.checkpoint(load())
    refute Raid.checkpoint(signal(load(), "gloomclaw"))
    halls = signal(load(), "system_daemons")
    assert position(halls) == {-44.1, -227.2, -54.2}
    hub = kill(halls, 30_495)
    assert position(hub) == @hub
    assert Raid.oculus_arrival() == @hub
    assert Context.distance(@hub, Raid.console_at()) <= 5
    run = signal(hub, "abstract_augmentation_algorithm")
    assert position(run) == {-21_900.6, 814.42, -14_383.5}
    run = signal(run, "abstract_augmentation_algorithm", :boss_reset)
    {_, run} = Raid.on_activate(%{name: "A", guid: 1}, %{creature_id: 65_632}, :plain, ctx(run))
    assert position(run) == {-21_900.6, 814.42, -14_383.5}
    assert position(kill(run, 31_885)) == {3299.0, -793.7, 3490.7}
    assert position(kill(run, 31_677)) == {3212.8, -694.9, -3599.5}
    assert position(kill(run, 48_177)) == {-4388.9, -824.0, 2629.7}
    assert position(signal(run, "limbo_infomatrix")) == {-9816.6, -723.875, -16_404.2}
    assert position(signal(run, "avatus")) == position(run)
    assert position(signal(run, "volatility_lattice")) == {16_822.6, -358.7, -17_820.4}
    assert position(signal(run, "maelstrom_authority")) == {7323.3, -252.8, -12_035.7}
    assert position(signal(run, "gloomclaw")) == {4296.1, -565.6, -17_093.2}
  end

  test "only actual branch gates open the weekly vortices; the third clear returns to Avatus" do
    run = load(~w(system_daemons maelstrom_authority))
    assert position(signal(run, "guardian_earth")) == @hub
    open = kill(run, 30_498)
    assert position(signal(open, "guardian_life")) == {9742.0, -526.0, 17_839.0}
    assert position(signal(open, "guardian_water")) == {-4052.0, -578.0, 17_844.0}

    for gate <- ~w(limbo_infomatrix volatility_lattice gloomclaw) do
      run = load(["system_daemons", gate, "pair_beta", "pair_delta"])
      assert position(signal(run, "guardian_water")) == @hub
      {_, floating} = run.roster.alpha
      run = signal(run, "guardian_#{floating}")
      assert position(run) == {-14_307.5, -551.8, 17_841.0}
      run = kill(run, 30_499)

      assert {actions, wiped} =
               Raid.on_signal(:boss_reset, %{boss: "guardian_#{floating}"}, ctx(run))

      assert [{:spawn, 30_499, _, %{tag: {:guardian, :earth}}}] = actions
      assert {[], _} = Raid.on_signal(:boss_reset, %{boss: "guardian_#{floating}"}, ctx(wiped))
      assert position(wiped) == position(run)
      id = Enum.find(30_502..30_504, &(Raid.guardian_of(&1) == floating))
      retry = kill(wiped, id)
      refute retry.seal_open
      final = kill(retry, 30_499)
      assert final.seal_open
      assert position(final) == @hub

      assert position(final |> signal("warmonger_chuna") |> signal("avatus")) ==
               @hub

      assert position(load(MapSet.to_list(final.done) ++ ~w(pair_alpha pair_beta pair_delta))) ==
               @hub
    end
  end
end
