defmodule BezgelorWorld.Script.LairRetailTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.StormtalonsLair

  defp spec(id) do
    [{_, spec}] = Registry.lookup(:creature, id)
    spec
  end

  test "Normal uses log health without scaling the Veteran kits" do
    for {normal, veteran, hp} <- [
          {17160, 33405, 117_590},
          {17166, 32703, 137_250},
          {17163, 33406, 225_000}
        ] do
      assert spec(normal).tuning["normal"].health == hp
      refute spec(veteran).tuning["veteran"]
    end
  end

  test "Normal Cross and Strike occupy separate phases" do
    normal = spec(17160).abilities
    strike = Enum.find(normal, &(&1.spell4_id == 38_751 and 2 in &1.phases))
    cross = Enum.find(normal, &(&1.spell4_id == 38_786))
    assert strike.phases == [2]
    assert strike.every_ms == 4000
    assert cross.phases == [1]
    veteran = spec(33405).abilities
    cross = Enum.find(veteran, &(&1.spell4_id == 38_786))
    assert cross.phases == [1, 2]
    assert Enum.sort(for a <- veteran, a.spell4_id == 38_751, do: a.phases) == [[2], [3]]
  end

  test "Tempest uses its own opening and Torrent resumes after it" do
    assert spec(17166).moo_spell == 39683
    refute spec(17166).interrupt_armor_recharge
    refute spec(32703).moo_spell
    assert spec(32703).interrupt_armor_recharge
    assert Enum.at(spec(17166).abilities, 1).resume_ms == 5000
  end

  test "Normal lightning resumes between Eyes; Veteran keeps its existing schedule" do
    assert List.last(spec(17163).phases).health_below == 55
    assert hd(spec(17163).abilities).phases == [1, 2]
    assert hd(spec(33406).abilities).phases == [1]
    assert List.last(spec(33406).phases).health_below == 50
  end

  test "late Gust death cannot cancel failure, even if delivered before the timeout" do
    ctx = %Context{now: -1000, state: %{gusts_at: -16001, failed: MapSet.new(), complete: false}}

    assert {[{:public_event, :fail, 145, 2381}], %{gusts_at: nil}} =
             StormtalonsLair.on_signal(:gusts_cleared, nil, ctx)
  end

  test "the 15 s boundary is inclusive regardless of message order" do
    ctx = %Context{now: -1000, state: %{gusts_at: -16000, failed: MapSet.new(), complete: false}}

    refute match?(
             {[{:public_event, :fail, _, _}], _},
             StormtalonsLair.on_timer(:swift_sweeper, nil, ctx)
           )

    {actions, state} = StormtalonsLair.on_signal(:gusts_cleared, nil, ctx)
    assert {:public_event, :advance, 145, 2487, 1} in actions
    assert :ok == StormtalonsLair.on_timer(:swift_sweeper, nil, %{ctx | state: state})
  end
end
