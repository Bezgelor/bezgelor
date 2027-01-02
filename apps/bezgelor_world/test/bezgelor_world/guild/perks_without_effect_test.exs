defmodule BezgelorWorld.Guild.PerksWithoutEffectTest do
  @moduledoc """
  A guild perk whose effect is not built yet can be neither bought nor activated: the member is told in chat and the guild
  keeps its influence. The rules of buying and activating are in `BezgelorWorld.Guild.CoreTest`.
  """
  use ExUnit.Case, async: true

  import BezgelorWorld.GuildFixtures

  alias BezgelorWorld.Guild.{Operations, Rules}

  @bank_tabs [36, 3, 7, 8, 9]
  # The six boosts, the summoned bank and the summoned repair vendor.
  @activated [6, 10, 17, 18, 19, 20, 27, 28]
  @flasks [16, 21, 22, 23, 25, 29, 37]
  @tiers [31, 32, 33, 34, 35]

  @rich 90_000_000

  defp ask(state, cid, operation, perk_id) do
    op = %{guild: {1, 7}, rank: 0, data: perk_id, text: "", operation: operation}
    Operations.dispatch(state, cid, op, now())
  end

  defp told(effects), do: for({:system_message, 1, text} <- effects, do: text)

  test "every perk of the client's table is one of the bank tabs or has no effect" do
    ids = Enum.map(BezgelorData.Store.guild_perks(), & &1.id)
    assert Enum.sort(ids) == Enum.sort(@bank_tabs ++ @activated ++ @flasks ++ @tiers)
    assert ids |> Enum.filter(&Rules.perk_works?/1) |> Enum.sort() == Enum.sort(@bank_tabs)
  end

  test "buying one is refused in chat, with every perk before it bought and the influence there" do
    for perk <- @activated ++ @flasks ++ @tiers do
      owned = Map.new(@tiers -- [perk], &{&1, nil})
      before = state(influence: @rich, perks: owned)
      {state, effects} = ask(before, 1, :purchase_perk, perk)

      assert state == before, "perk #{perk}"

      assert told(effects) == [
               "This guild perk doesn't work yet, so it can't be bought. No influence was spent."
             ]

      assert ops(effects) == [] and broadcast(effects) == []
    end
  end

  test "one a guild already has stays, and activating it is refused in chat" do
    for perk <- @activated do
      before = state(influence: @rich, perks: %{perk => nil})
      {state, effects} = ask(before, 1, :activate_perk, perk)

      assert state == before, "perk #{perk}"
      assert Map.has_key?(guild_in(state).perks, perk)

      assert told(effects) == [
               "This guild perk doesn't work yet, so it can't be activated. No influence was spent."
             ]

      assert ops(effects) == [] and broadcast(effects) == []
    end
  end

  test "the bank tabs are bought as before" do
    state =
      Enum.reduce(@bank_tabs, state(influence: @rich), fn perk, state ->
        {state, effects} = ask(state, 1, :purchase_perk, perk)
        assert told(effects) == []
        assert Enum.any?(ops(effects), &match?({:spend_influence, 7, _}, &1))
        state
      end)

    assert guild_in(state).perks |> Map.keys() |> Enum.sort() == Enum.sort(@bank_tabs)

    assert guild_in(state).influence ==
             @rich - (100_000 + 250_000 + 500_000 + 750_000 + 1_000_000)
  end

  test "everything else is answered as before" do
    owner = state(influence: @rich, perks: %{10 => nil, 36 => nil})

    for {cid, operation, perk, result} <- [
          # someone who may not spend influence
          {3, :purchase_perk, 6, :rank_lacks_sufficient_permissions},
          {1, :purchase_perk, 99_999, :perk_does_not_exist},
          {1, :purchase_perk, 10, :perk_is_already_unlocked},
          {1, :activate_perk, 6, :requires_perk_purchase},
          {1, :activate_perk, 36, :perk_not_activateable}
        ] do
      {state, effects} = ask(owner, cid, operation, perk)
      assert state == owner
      assert result in results(sent(effects, cid)), "#{operation} #{perk}"
      assert told(effects) == []
    end
  end
end
