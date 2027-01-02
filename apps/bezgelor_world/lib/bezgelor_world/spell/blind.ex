defmodule BezgelorWorld.Spell.Blind do
  @moduledoc """
  The Blind crowd control (CCState 15): its holder's attacks are deflected more often.

  The amount is the row's own. A CCStateSet effect names a CCStateAdditionalData row of its state in
  `dataBits07`, and the tooltips print that row's `dataFloat00`: "Blind: Hinders vision and reduces Hit
  Chance by $(cc=138084.dataFloat00pct)" (Incapacitate, text 508511) and "increases chance to be Deflected
  by $(cc=110721.dataFloat00pct)" (text 444374). The five Blind rows hold 0.2 (19, 91 and 123), 0.5 (178)
  and 1.0 (136). An effect that names no such row takes no Hit Chance: the client gives it no amount.

  Of several Blinds the strongest counts (designed, docs/design/designed-values.md).
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Auras

  @blind 15

  @doc "What the aura of a CCStateSet `effect` of state `cc` carries: a Blind's `blind`, the Hit Chance it takes."
  @spec aura_fields(non_neg_integer(), map()) :: map()
  def aura_fields(@blind, effect) do
    case Store.cc_state_additional_data(Map.get(effect, :dataBits07)) do
      %{ccStatesId: @blind, dataFloat00: amount} when is_number(amount) and amount > 0 ->
        %{blind: min(amount / 1, 1.0)}

      _ ->
        %{}
    end
  end

  def aura_fields(_cc, _effect), do: %{}

  @doc "The Blinds among a unit's auras, as its unit map carries them (`:blinds`)."
  @spec auras(map()) :: [map()]
  def auras(auras), do: for(%{blind: _amount} = aura <- Map.values(auras), do: aura)

  @doc "The Hit Chance (0.0 to 1.0) that `blinds` (`auras/1`) take from their holder at `now`."
  @spec hit_chance_lost([map()], integer()) :: float()
  def hit_chance_lost(blinds, now) do
    for(aura <- blinds, not Auras.expired?(aura, now), do: aura.blind)
    |> Enum.max(fn -> 0.0 end)
  end
end
