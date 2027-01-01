defmodule Bezgelor.Module.Api do
  @moduledoc """
  What a module may do to the game beyond its hooks (design 3.7): a narrow API, so a module never reaches into
  zone or database state.

    * `character/2`: a character the module owns, made on first use; it never logs in.
    * `mint/3`: credits, counted against the module's daily cap.
    * `Bezgelor.Module.Api.Market`: act in the commodity exchange and the auction house as a module character.

  The functions are carried out by the world server, which registers itself as the backend at start
  (`put_backend/1`); this app depends on nothing of the game. Every call names the module and its realm, and
  everything it mints or does shows in the economy events with `source: :module` and `module: id`.

  A call's `ctx` is a map with `:module` (the module's id) and `:settings` (its settings, read for the daily caps
  `mint_items_per_day` and `mint_credits_per_day`); a market call also takes the character from `character/2`.
  """

  @backend_key {__MODULE__, :backend}

  @type ctx :: %{
          required(:module) => atom(),
          required(:settings) => map(),
          optional(atom()) => term()
        }
  @type character :: %{id: integer(), name: String.t()}

  @doc "Register the module that carries out the API (the world server does, at start)."
  @spec put_backend(module() | nil) :: :ok
  def put_backend(nil) do
    :persistent_term.erase(@backend_key)
    :ok
  end

  def put_backend(module) when is_atom(module), do: :persistent_term.put(@backend_key, module)

  @doc "The registered backend, or nil."
  @spec backend() :: module() | nil
  def backend, do: :persistent_term.get(@backend_key, nil)

  @doc """
  The module's character `name` on its realm, made on the first call (an account of kind `module`). A name is
  letters and single spaces, 3 to 24 characters, and a name another character has cannot be used.
  """
  @spec character(ctx(), String.t()) :: {:ok, character()} | {:error, term()}
  def character(ctx, name), do: call(:character, [ctx, name])

  @doc """
  Mint into a module character. `kind` is `:credits` with `%{character_id: id, amount: n}`. The amount counts
  against `mint_credits_per_day` of the module's settings: `{:error, :cap}` when it would pass it (nothing is
  minted then). The credits arrive as a gain with `source: :module`.

  Items are minted by the market call that sells them (`Bezgelor.Module.Api.Market`), so an item never exists
  outside an order or a listing; they count against `mint_items_per_day`.
  """
  @spec mint(:credits, map(), ctx()) :: :ok | {:error, :cap | term()}
  def mint(kind, spec, ctx), do: call(:mint, [kind, spec, ctx])

  @doc false
  def call(fun, args) do
    case backend() do
      nil -> {:error, :no_backend}
      mod -> apply(mod, fun, args)
    end
  end
end
