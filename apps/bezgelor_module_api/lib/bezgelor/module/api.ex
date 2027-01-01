defmodule Bezgelor.Module.Api do
  @moduledoc """
  What a module may do to the game beyond its hooks (design 3.7): a narrow API, so a module never reaches into
  zone or database state.

    * `character/2`: a character the module owns, made on first use; it never logs in.
    * `mint/3`: credits, counted against the module's daily cap.
    * `mail_reward/3`: items and credits to a player's character by system mail, once per key.
    * `grant_title/3`: a title for a player's character.
    * `tell/3`: a line in a player's chat.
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

  @doc """
  Send a player's character a reward by system mail, exactly once. `reward` is
  `%{key: key, subject: text, message: text, items: [{item_id, count}], credits: n, sender: name}`; `message`,
  `items`, `credits` and `sender` ("Server") may be left out, but there must be an item or credits, and at most ten
  attachments.

  `key` names what the reward is for ("slow_and_steady:10"), up to 128 characters. The first call with a key sends the
  mail and stores the key in the same transaction; a later one sends nothing and answers `{:ok, :already_sent}`, also
  after a restart and from two places at once. On an error nothing is stored, so the module may try again with the
  same key. The mail log and the mail events name the source `module:<id>`. Rewards do not count against the
  module's daily caps: each can be paid once only. Call this from an event or the module's own process, not from a
  filter or a check, which must not use the database.
  """
  @spec mail_reward(ctx(), integer(), map()) :: {:ok, :sent | :already_sent} | {:error, term()}
  def mail_reward(ctx, character_id, reward), do: call(:mail_reward, [ctx, character_id, reward])

  @doc """
  Give a player's character the title `title_id` (CharacterTitle), online or not. A character that has it keeps it, and
  nothing else happens, so a call may be repeated. Like `mail_reward/3`, not from a filter or a check.
  """
  @spec grant_title(ctx(), integer(), pos_integer()) :: :ok | {:error, term()}
  def grant_title(ctx, character_id, title_id),
    do: call(:grant_title, [ctx, character_id, title_id])

  @doc "Say a line in a character's chat, as the server does. Nobody is told when the character is not in the world."
  @spec tell(ctx(), integer(), String.t()) :: :ok | {:error, term()}
  def tell(ctx, character_id, text), do: call(:tell, [ctx, character_id, text])

  @doc false
  def call(fun, args) do
    case backend() do
      nil -> {:error, :no_backend}
      mod -> apply(mod, fun, args)
    end
  end
end
