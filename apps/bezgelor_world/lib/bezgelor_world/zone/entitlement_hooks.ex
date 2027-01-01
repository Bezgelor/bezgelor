defmodule BezgelorWorld.Zone.EntitlementHooks do
  @moduledoc """
  The zone's side of entitlement buffs (`BezgelorWorld.Account.EntitlementEffects`): a
  one-line hook in `BezgelorWorld.Zone.Instance` calls `entered/2` when a player joins, and
  another `changed/2` when what the player holds changed in play.

  It reads the character's entitlements once, records the XP bonus in the player's info
  (`:xp_bonus`, used by `Zone.PlayerQuests.grant_xp/3`, so nothing is read per XP gain) and
  has the buff spells cast on the player the way the class passives are (`{:spec_auras, ...}`).
  """

  alias BezgelorWorld.Account.EntitlementEffects

  require Logger

  @doc "A player entered the zone: its entitlement buffs go on."
  @spec entered(map(), non_neg_integer()) :: map()
  def entered(state, guid), do: update(state, guid, [])

  @doc "The entitlements of a player in the zone changed: the buffs it holds now go on, the others come off."
  @spec changed(map(), non_neg_integer()) :: map()
  def changed(state, guid),
    do: update(state, guid, get_in(state.player_info, [guid, :entitlement_buffs]) || [])

  defp update(state, guid, had) do
    case state.player_info[guid] do
      %{character: %{id: character_id, account_id: account_id}} = info
      when is_integer(character_id) and is_integer(account_id) ->
        spells = EntitlementEffects.persistent_spells(character_id, account_id)
        bonus = EntitlementEffects.xp_bonus(spells)

        if spells != had do
          Logger.info("[Entitlement] buffs #{inspect(spells)} on the player (XP bonus #{bonus})", character_id: character_id)
          send(self(), {:spec_auras, guid, had -- spells, spells -- had})
        end

        # The buffs' RewardPropertyModifier is in `xp_bonus`: its aura is not counted again.
        info = info |> Map.put(:xp_bonus, bonus) |> Map.put(:entitlement_buffs, spells)
        put_in(state.player_info[guid], info)

      _ ->
        state
    end
  rescue
    error ->
      Logger.error("[Entitlement] buffs not updated: #{Exception.message(error)}")
      state
  end
end
