defmodule BezgelorWorld.Rewards.BoomBox do
  @moduledoc """
  The daily Boom-Box: one in the account inventory with the first world entry of a login day
  (`BezgelorWorld.Rewards.DailyLogin`), for an account that has a home.

  From the client: AccountItem 29 gives the Boom-Box (item 44359) and has a cooldown group of its own, the
  Account Inventory window counts and highlights that item alone, and the tooltips of the four Elite plugs of a
  home (Mineral Deposit, Relic Excavation, Thicket, Garden) say that their FABkits come from nothing else. What one
  holds is recorded (`BezgelorData.DecorSources.chest/1`: decor and those four FABkits).

  How often a player got one is in no table. Ours: one for each login day, none while another waits, and only for
  an account with a residence, since all it holds here is for a home. None is given when `decor` in
  `BezgelorWorld.Loot.Config` is 0. docs/design/designed-values.md, "Housing plug and remodel sources".
  """

  alias BezgelorDb.{AccountItems, Housing}
  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Loot.DecorFinds

  @account_item 29

  @doc "The AccountItem row of the Boom-Box."
  @spec account_item() :: pos_integer()
  def account_item, do: @account_item

  @doc "Give the account its Boom-Box of a new login day. Returns the packets for its client."
  @spec new_day(integer()) :: [struct()]
  def new_day(account_id) do
    with true <- DecorFinds.scale() > 0,
         true <- Housing.account_residence?(account_id),
         false <- Enum.any?(AccountItems.list(account_id), &(&1.account_item_id == @account_item)),
         {:ok, packets} <- Items.grant(account_id, @account_item) do
      packets
    else
      _ -> []
    end
  end
end
