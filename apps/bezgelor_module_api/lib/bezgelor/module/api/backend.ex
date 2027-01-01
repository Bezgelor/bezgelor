defmodule Bezgelor.Module.Api.Backend do
  @moduledoc "What the world server implements for `Bezgelor.Module.Api`."

  alias Bezgelor.Module.Api

  @callback character(Api.ctx(), String.t()) :: {:ok, Api.character()} | {:error, term()}
  @callback mint(:credits, map(), Api.ctx()) :: :ok | {:error, term()}
  @callback mail_reward(Api.ctx(), integer(), map()) ::
              {:ok, :sent | :already_sent} | {:error, term()}
  @callback grant_title(Api.ctx(), integer(), pos_integer()) :: :ok | {:error, term()}
  @callback tell(Api.ctx(), integer(), String.t()) :: :ok | {:error, term()}
  @callback place_order(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  @callback post_auction(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  @callback buy(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
  @callback item_value(Api.ctx(), non_neg_integer()) :: non_neg_integer()
  @callback open_quantity(Api.ctx(), Api.character(), non_neg_integer()) :: non_neg_integer()
  @callback bid(Api.ctx(), Api.character(), map()) :: {:ok, map()} | {:error, term()}
end
