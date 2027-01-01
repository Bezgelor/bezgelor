defmodule Bezgelor.Module.ApiTest do
  use ExUnit.Case, async: false

  alias Bezgelor.Module.Api
  alias Bezgelor.Module.Api.Market

  defmodule Backend do
    @moduledoc false
    def character(ctx, name), do: {:ok, %{id: 1, name: "#{ctx.module}:#{name}"}}
    def mint(kind, spec, _ctx), do: {:ok, {kind, spec}}
    def mail_reward(ctx, id, reward), do: {:ok, {ctx.module, id, reward.key}}
    def grant_title(ctx, id, title_id), do: {:title, ctx.module, id, title_id}
    def tell(ctx, id, text), do: {:told, ctx.module, id, text}
    def place_order(_ctx, who, order), do: {:ok, {:order, who.id, order}}
    def post_auction(_ctx, who, listing), do: {:ok, {:auction, who.id, listing}}
    def buy(_ctx, who, listing), do: {:ok, {:buy, who.id, listing}}
    def bid(_ctx, who, bid), do: {:ok, {:bid, who.id, bid}}
  end

  setup do
    previous = Api.backend()
    on_exit(fn -> Api.put_backend(previous) end)
    :ok
  end

  @ctx %{module: :m, settings: %{}}

  test "without a backend every call is refused" do
    Api.put_backend(nil)
    assert {:error, :no_backend} = Api.character(@ctx, "Name")
    assert {:error, :no_backend} = Api.mint(:credits, %{}, @ctx)
    assert {:error, :no_backend} = Api.mail_reward(@ctx, 1, %{key: "k"})
    assert {:error, :no_backend} = Api.grant_title(@ctx, 1, 78)
    assert {:error, :no_backend} = Api.tell(@ctx, 1, "Hello.")
    assert {:error, :no_backend} = Market.place_order(@ctx, %{id: 1}, %{})
  end

  test "calls reach the registered backend" do
    Api.put_backend(Backend)
    assert {:ok, %{name: "m:Name"}} = Api.character(@ctx, "Name")
    assert {:ok, {:credits, %{amount: 1}}} = Api.mint(:credits, %{amount: 1}, @ctx)
    assert {:ok, {:m, 1, "k"}} = Api.mail_reward(@ctx, 1, %{key: "k"})
    assert {:title, :m, 1, 78} = Api.grant_title(@ctx, 1, 78)
    assert {:told, :m, 1, "Hello."} = Api.tell(@ctx, 1, "Hello.")
    assert {:ok, {:order, 1, %{x: 1}}} = Market.place_order(@ctx, %{id: 1}, %{x: 1})
    assert {:ok, {:auction, 1, %{x: 2}}} = Market.post_auction(@ctx, %{id: 1}, %{x: 2})
    assert {:ok, {:buy, 1, %{x: 3}}} = Market.buy(@ctx, %{id: 1}, %{x: 3})
    assert {:ok, {:bid, 1, %{x: 4}}} = Market.bid(@ctx, %{id: 1}, %{x: 4})
  end
end
