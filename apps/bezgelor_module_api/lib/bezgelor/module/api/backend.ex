defmodule Bezgelor.Module.Api.Backend do
  @moduledoc "What the world server implements for `Bezgelor.Module.Api`."

  alias Bezgelor.Module.Api

  @callback character(Api.ctx(), String.t()) :: {:ok, Api.character()} | {:error, term()}
  @callback mint(:credits, map(), Api.ctx()) :: :ok | {:error, term()}
  @callback place_order(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  @callback post_auction(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  @callback buy(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  @callback bid(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
end
