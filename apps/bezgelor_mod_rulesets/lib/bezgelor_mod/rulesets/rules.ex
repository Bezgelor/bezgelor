defmodule BezgelorMod.Rulesets.Rules do
  @moduledoc """
  What the rulesets do, as pure functions of a hook's payload and the character's active rulesets. Every rule of every
  active ruleset applies: shares multiply, and the first refusal is the answer.
  """

  alias Bezgelor.Hooks.{MayEquip, MayInteract, PlayerDeath, RestAccrual, XpAward}
  alias BezgelorMod.Rulesets.Ruleset

  # Item qualities: 1 is grey, 2 white.
  @plain_quality 2
  # Item2Family: 26 costumes, 28 gathering tools.
  @free_families [26, 28]

  @not_a_fall [:player, :stuck, :gm]

  @type active :: [Ruleset.id()]

  @doc "The experience a character with these rulesets gets."
  @spec xp(XpAward.t(), active(), map()) :: XpAward.t()
  def xp(%XpAward{} = award, [], _settings), do: award
  def xp(%XpAward{source: :gm} = award, _active, _settings), do: award

  def xp(%XpAward{} = award, active, settings),
    do: Enum.reduce(active, award, &xp_rule(&1, &2, settings))

  defp xp_rule(:lunatic, award, _settings), do: %{scale(award, 0.0) | rested: false}
  defp xp_rule(:exhaustion, award, _settings), do: %{award | rested: false}

  defp xp_rule(:slow_and_steady, %{source: :kill} = award, settings),
    do: scale(award, settings.slow_kill_share)

  defp xp_rule(_ruleset, award, _settings), do: award

  defp scale(award, factor) do
    %{
      award
      | amount: round(award.amount * factor),
        modifiers: award.modifiers ++ [{:rulesets, factor}]
    }
  end

  @doc "What a death costs: a share of the level with Slow & Steady, on top of what another module takes."
  @spec death(PlayerDeath.t(), active(), map()) :: PlayerDeath.t()
  def death(%PlayerDeath{} = death, active, %{slow_death_share: share}) do
    if :slow_and_steady in active and counts?(death) and share > 0 do
      %{
        death
        | xp_loss: min(death.xp_loss + share, 1.0),
          message:
            add_line(
              death.message,
              "Slow & Steady: this death costs up to #{percent(share)}% of the experience the level takes."
            )
      }
    else
      death
    end
  end

  @doc "Does this death end a Hardcore run?"
  @spec fall?(PlayerDeath.t(), active()) :: boolean()
  def fall?(%PlayerDeath{} = death, active), do: :hardcore in active and counts?(death)

  # A death to another player, in a battleground or an arena, by Stuck or by a Game Master is no death to a ruleset.
  defp counts?(%PlayerDeath{place: :pvp}), do: false
  defp counts?(%PlayerDeath{cause: cause}), do: cause not in @not_a_fall

  defp add_line(nil, line), do: line
  defp add_line(text, line), do: text <> " " <> line

  @doc "A share as a percentage, without a needless decimal: 0.05 is 5, 0.125 is 12.5."
  @spec percent(number()) :: String.t()
  def percent(share) do
    tenths = round(share * 1_000)
    if rem(tenths, 10) == 0, do: "#{div(tenths, 10)}", else: "#{tenths / 10}"
  end

  @doc "The rested experience that is added."
  @spec rest(RestAccrual.t(), active()) :: RestAccrual.t()
  def rest(%RestAccrual{} = rest, active),
    do: if(:exhaustion in active, do: %{rest | amount: 0}, else: rest)

  @doc "May the item be put on?"
  @spec equip(MayEquip.t(), active()) :: :ok | {:deny, String.t()}
  def equip(%MayEquip{} = item, active) do
    if :vagrant in active and not plain?(item),
      do: {:deny, "Vagrant: only grey and white gear without runes can be put on."},
      else: :ok
  end

  @doc "Is this gear a Vagrant can wear? Takes what `MayEquip` and `Bezgelor.Module.Caller.worn/1` say of an item."
  @spec plain?(map()) :: boolean()
  def plain?(%{family_id: family}) when family in @free_families, do: true

  def plain?(%{quality: quality, runes: runes}),
    do: (quality || 0) <= @plain_quality and runes == 0

  @doc "May runes be installed?"
  @spec install_rune(active()) :: :ok | {:deny, String.t()}
  def install_rune(active) do
    if :vagrant in active,
      do: {:deny, "Vagrant: no runes can be installed."},
      else: :ok
  end

  @doc """
  May the two deal with each other (or the one use the market or the group finder)? The answer is told to whoever asked,
  who can be the other side, so it names no "you".
  """
  @spec interact(MayInteract.t(), active(), active(), map()) :: :ok | {:deny, String.t()}
  def interact(%MayInteract{} = deal, active, other_active, settings) do
    case {:hardcore in active, :hardcore in other_active} do
      {false, false} -> :ok
      {true, false} -> refuse_alone(deal)
      {false, true} -> {:deny, only_hardcore()}
      {true, true} -> within(deal, settings.hardcore_level_range)
    end
  end

  defp refuse_alone(%{kind: :market}),
    do: {:deny, "Hardcore: no auction house and no commodities exchange."}

  defp refuse_alone(%{kind: :group_finder}), do: {:deny, "Hardcore: no group finder."}
  defp refuse_alone(_deal), do: {:deny, only_hardcore()}

  defp only_hardcore,
    do: "Hardcore characters trade, group and send valuables only with other Hardcore characters."

  defp within(%{level: level, other_level: other}, range)
       when is_integer(level) and is_integer(other) and abs(level - other) > range do
    {:deny,
     "Hardcore characters trade, group and send valuables only within #{range} levels of each other."}
  end

  defp within(_deal, _range), do: :ok

  @doc """
  Why a character with the rulesets `active` cannot take on `id` as well, or nil. Lunatic gives no experience, so the
  rulesets about earning it make no sense with it.
  """
  @spec conflict(Ruleset.id(), active()) :: Ruleset.id() | nil
  def conflict(:lunatic, active), do: Enum.find(active, &(&1 in [:slow_and_steady, :exhaustion]))

  def conflict(id, active) when id in [:slow_and_steady, :exhaustion],
    do: if(:lunatic in active, do: :lunatic)

  def conflict(_id, _active), do: nil
end
