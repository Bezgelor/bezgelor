defmodule BezgelorWorld.Storefront.Mode do
  @moduledoc """
  The storefront's economy toggle (master plan decision 3):

      config :bezgelor_world, :storefront_mode, :paid   # the default
      config :bezgelor_world, :storefront_mode, :free

    * **`:paid`**: prices are real. The premium currencies (Protobucks, NCoin) exist
      only by game master grant (`/c currency account add ...`, `/c account currency add`,
      the portal's account page). Service tokens also come from the store's offers.
      Omnibits and Cosmic Reward Points also come from the designed free sources (daily
      login satchels, reward tracks, store purchases), so a free player has something to
      spend.
    * **`:free`**: the catalog shows every price as 0 and a purchase costs nothing
      (it is granted). The free store hands out items; account currencies are not part
      of it. Service-token costs elsewhere (costume dyes, the stylist, paths) are waived.
      Purchases are still recorded, with the list price, so the portal shows what
      players would have paid, and they still earn Cosmic Reward Points on the list
      price.

  The mode is read on every request (`Application.get_env/3`), so it can change at
  runtime (`Application.put_env(:bezgelor_world, :storefront_mode, :free)`) without a
  restart; clients see the new prices the next time they open the store (the catalog
  is re-sent), and a purchase is always priced with the mode at the time it is made.
  """

  @modes [:paid, :free]

  @doc "The current mode."
  @spec current() :: :paid | :free
  def current do
    case Application.get_env(:bezgelor_world, :storefront_mode, :paid) do
      mode when mode in @modes -> mode
      "free" -> :free
      _ -> :paid
    end
  end

  @doc "Are purchases free?"
  @spec free?() :: boolean()
  def free?, do: current() == :free

  @doc "Change the mode at runtime (the portal and tests); it is not persisted."
  @spec put(:paid | :free) :: :ok
  def put(mode) when mode in @modes, do: Application.put_env(:bezgelor_world, :storefront_mode, mode)

  @doc "The modes."
  def modes, do: @modes
end
