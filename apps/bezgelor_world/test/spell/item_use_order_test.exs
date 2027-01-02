defmodule BezgelorWorld.Spell.ItemUseOrderTest do
  @moduledoc """
  When an item is used up during its cast (`Spell.Caster`). An item whose spell gives something to keep, in any execution
  or by a spell it leads to, is used up before the first execution and once for the whole cast; the others are used up as
  the first execution runs. A cast that ends before its first execution uses nothing up.

  No item of the client has such a gift in a later step, so the casts here are other spells of the client's tables.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellInterrupted1
  alias BezgelorWorld.Spell.Caster

  @unit %{guid: 0x2000_0001, position: {1.0, 2.0, 3.0}, rotation: {1.5, 0.0, 0.0}}
  @use %{guid: 77, item_id: 85_734, character_id: 1}

  # Mortar Projectile (Multiphase, 0 and 6000 ms): its second phase alone casts 63495, which has the AchievementAdvance row.
  @second_phase 31_318
  # Levian Bay Water Spray: a channel of 21 pulses with an AchievementAdvance row.
  @channel 32_214
  # "Create Retrosaur (Gold)" (item 91016): GiveItemToPlayer, 1 s.
  @one_step 87_478
  # Greko's Black Label (item 37043): a drink, a channel of 6 pulses that gives nothing to keep.
  @drink 59_856

  defp start(spell4_id, now \\ 0) do
    request = %{spell4_id: spell4_id, client_cast_id: 5, item_use: @use}
    {caster, actions} = Caster.cast(Caster.new(), request, @unit, now)
    assert [{:schedule, delay, cast_id}] = Enum.filter(actions, &match?({:schedule, _, _}, &1))
    {caster, cast_id, now + delay}
  end

  # Every execution from `now` on: [{time, actions}].
  defp run(caster, cast_id, now, done \\ []) do
    {caster, actions} = Caster.execute(caster, cast_id, @unit, now)
    done = [{now, actions} | done]

    case Enum.find(actions, &match?({:schedule, _, ^cast_id}, &1)) do
      {:schedule, delay, _} -> run(caster, cast_id, now + delay, done)
      nil -> Enum.reverse(done)
    end
  end

  defp item_actions(runs),
    do:
      for(
        {at, actions} <- runs,
        a <- actions,
        elem(a, 0) in [:item_used, :item_used_first, :progression_item_used],
        do: {at, a}
      )

  defp gos(runs),
    do: for({at, actions} <- runs, {:to_all, :server_spell_go, _} <- actions, do: at)

  describe "gives_to_keep?/1" do
    test "a gift in the spell's own rows, in a later phase, by a repeated and by a random spell it casts" do
      # Blueprint: Green Marauder Lantern (a recipe), Retrosaur Gilding Catalyst (an item)
      assert Caster.gives_to_keep?(83_838)
      assert Caster.gives_to_keep?(@one_step)
      assert Caster.gives_to_keep?(@second_phase)
      # a Proxy row that repeats, and a ProxyRandomExclusive one
      assert Caster.gives_to_keep?(32_213)
      assert Caster.gives_to_keep?(75_830)
    end

    test "food, a drink and a standing that lasts for a time give nothing to keep" do
      refute Caster.gives_to_keep?(82_357)
      refute Caster.gives_to_keep?(@drink)
      refute Caster.gives_to_keep?(3_221)
    end
  end

  test "a gift in the second phase: the item comes before the first phase, and no phase uses another" do
    {caster, cast_id, at} = start(@second_phase)

    assert {^caster, [{:item_used_first, @use, ^cast_id}]} =
             Caster.execute(caster, cast_id, @unit, at)

    runs = caster |> Caster.item_used(cast_id) |> run(cast_id, at)
    assert gos(runs) == [at, at + 6_000]
    assert item_actions(runs) == []
  end

  test "a gift at every pulse of a channel: one item for all of them" do
    {caster, cast_id, at} = start(@channel)

    assert {^caster, [{:item_used_first, @use, ^cast_id}]} =
             Caster.execute(caster, cast_id, @unit, at)

    runs = caster |> Caster.item_used(cast_id) |> run(cast_id, at)
    assert length(gos(runs)) == 21
    assert item_actions(runs) == []
  end

  test "without the item no step runs, the later ones neither, and the client is told that the cast is over" do
    for spell <- [@second_phase, @channel, @one_step] do
      {caster, cast_id, at} = start(spell)
      {caster, [{:item_used_first, @use, ^cast_id}]} = Caster.execute(caster, cast_id, @unit, at)
      {caster, actions} = Caster.item_missing(caster, cast_id, @unit.guid)

      assert [
               {:to_caster, :server_spell_interrupted1, own},
               {:to_others, :server_spell_interrupted1, _}
             ] = actions

      assert own ==
               encode(%ServerSpellInterrupted1{
                 server_unique_id: cast_id,
                 cast_result: Caster.cast_results().spell_unknown,
                 cancel_cast: true
               })

      refute Caster.casting?(caster)
      assert caster.cooldowns == %{}
      assert {^caster, []} = Caster.execute(caster, cast_id, @unit, at + 6_000)
    end
  end

  test "a cast stopped before its first execution uses nothing up" do
    {caster, cast_id, at} = start(@one_step)
    {caster, actions} = Caster.stop(caster, cast_id, @unit.guid)

    assert item_actions([{at, actions}]) == []
    assert {_caster, []} = Caster.execute(caster, cast_id, @unit, at)
  end

  test "a drink is used up at the first pulse, and only there" do
    {caster, cast_id, at} = start(@drink)
    runs = run(caster, cast_id, at)
    assert length(gos(runs)) == 6
    assert item_actions(runs) == [{at, {:item_used, @use}}]
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
