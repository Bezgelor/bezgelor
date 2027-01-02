defmodule BezgelorWorld.Scripts.PowerByProxy.Powers do
  @moduledoc """
  The powers Drusera lends the players in "Power by Proxy": a spell of hers ("DruseraGivesPower") puts a one-button
  action bar up (an ActionBarSet effect, in the FloatingSpellBar), and the button's spell is the power. Her blessing for the
  assaults has a bar of three.

  Who has which bar follows from the event's open steps and, in the chasm, from where the player is
  (`wanted/2`). A bar that is missing (the step just opened, a relog, a death, a member who comes later) is given
  within half a second, one that is out of place is taken away.
  """

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PowerByProxy
  alias BezgelorWorld.Scripts.PowerByProxy.{Assaults, Chasm, Gardens, Glade, Village}

  # (the gift spells are multiphase: the bar's aura comes a second or more after the cast)
  @gift_ms 4_000

  @doc "The gift spell whose bar the player should have now, or nil."
  @spec wanted(map(), PowerByProxy.state()) :: non_neg_integer() | nil
  def wanted(player, state) do
    cond do
      Glade.growing?(state) -> Glade.gift()
      Chasm.raising?(state) and Chasm.inside?(player.position) -> Chasm.gift()
      Village.creating?(state) -> Village.life_gift()
      Village.building?(state) -> Village.building_gift()
      true -> Gardens.wanted(state) || Assaults.wanted(state)
    end
  end

  @doc "Every gift spell."
  def gifts,
    do: [
      Glade.gift(),
      Chasm.gift(),
      Village.life_gift(),
      Village.building_gift(),
      Assaults.blessing() | Gardens.gifts()
    ]

  @doc "The powers themselves, each the button of its gift's bar (for the Wind Blast the spell it casts at the swarms)."
  def spells,
    do: [Glade.power(), Chasm.power(), Village.life(), Village.building() | Gardens.spells()]

  @doc "Give and take the bars: `{actions, state}`."
  def check(players, state, ctx) do
    Enum.reduce(players, {[], state}, fn player, {actions, state} ->
      want = wanted(player, state)

      taken =
        for gift <- gifts(),
            gift != want,
            Context.has_aura?(ctx, player.guid, gift),
            do: {:remove_aura, player.guid, gift}

      if want == nil or Context.has_aura?(ctx, player.guid, want) or
           recent?(state.gifts[player.guid], want, Context.now(ctx)) do
        {actions ++ taken, state}
      else
        {actions ++ taken ++ [{:apply_aura, player.guid, want}],
         put_in(state.gifts[player.guid], {want, Context.now(ctx)})}
      end
    end)
  end

  defp recent?({gift, at}, gift, now), do: now - at < @gift_ms
  defp recent?(_last, _gift, _now), do: false

  defmodule Casts do
    @moduledoc "The powers' casts, told to the map script (`BezgelorWorld.Scripts.PowerByProxy`)."
    use BezgelorWorld.Script, spell: [57_636, 57_704, 58_856, 58_824, 60_515, 57_598, 58_706]

    @impl true
    def on_cast(player, spell4_id, targets, _ctx),
      do: [{:signal, :map, :power, %{player: player, spell: spell4_id, targets: targets}}]
  end
end
