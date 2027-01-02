defmodule BezgelorCrypto.RC4 do
  @moduledoc """
  RC4/ARC4 stream cipher implementation.

  RC4 is a symmetric stream cipher - the same key and state is used for both
  encryption and decryption. Each cipher instance maintains state that advances
  with each byte processed, so separate instances are needed for send/receive.

  Note: The Erlang crypto state is mutable - subsequent calls to crypto_update
  advance the internal state. We return the same state reference for API
  consistency but the state is modified in-place.

  Some Erlang builds (the official Windows one, for example) link an OpenSSL without RC4. There the
  cipher runs in plain Elixir instead, and its state is immutable: always use the returned state.

  ## Usage

      # Initialize with session key
      state = BezgelorCrypto.RC4.init(session_key)

      # Encrypt data (modifies state in-place)
      {encrypted, state} = BezgelorCrypto.RC4.crypt(state, plaintext)

      # Decrypt data (same operation)
      {decrypted, state} = BezgelorCrypto.RC4.crypt(state, ciphertext)
  """

  import Bitwise

  @typedoc "The native cipher state, or the fallback's permutation table and its two indexes."
  @type t :: :crypto.crypto_state() | {:rc4_elixir, map(), byte(), byte()}

  @doc """
  Initialize a new RC4 cipher state with the given key.
  """
  @spec init(binary()) :: t()
  def init(key) when is_binary(key) do
    if native?() do
      # true = encrypt mode (same as decrypt for RC4)
      :crypto.crypto_init(:rc4, key, true)
    else
      init_fallback(key)
    end
  end

  @doc false
  # Public for the tests, which check it on builds that have the native cipher too.
  def init_fallback(key) when byte_size(key) in 1..256 do
    table = Map.new(0..255, &{&1, &1})

    {table, _j} =
      Enum.reduce(0..255, {table, 0}, fn i, {table, j} ->
        si = Map.fetch!(table, i)
        j = band(j + si + :binary.at(key, rem(i, byte_size(key))), 255)
        {%{table | i => Map.fetch!(table, j), j => si}, j}
      end)

    {:rc4_elixir, table, 0, 0}
  end

  defp native?, do: :rc4 in :crypto.supports(:ciphers)

  @doc """
  Encrypt or decrypt data using RC4.

  Returns the processed data and the cipher state (state is mutable).
  RC4 is symmetric - encrypt and decrypt use the same operation.
  """
  @spec crypt(t(), binary()) :: {binary(), t()}
  def crypt({:rc4_elixir, table, i, j}, data) when is_binary(data) do
    crypt_fallback(data, table, i, j, [])
  end

  def crypt(state, data) when is_binary(data) do
    result = :crypto.crypto_update(state, data)
    # State is mutable, but we return it for API consistency
    {result, state}
  end

  defp crypt_fallback(<<byte, rest::binary>>, table, i, j, acc) do
    i = band(i + 1, 255)
    si = Map.fetch!(table, i)
    j = band(j + si, 255)
    sj = Map.fetch!(table, j)
    table = %{table | i => sj, j => si}
    key_byte = Map.fetch!(table, band(si + sj, 255))
    crypt_fallback(rest, table, i, j, [bxor(byte, key_byte) | acc])
  end

  defp crypt_fallback(<<>>, table, i, j, acc) do
    {acc |> Enum.reverse() |> :binary.list_to_bin(), {:rc4_elixir, table, i, j}}
  end

  @doc """
  Encrypt data (alias for crypt/2 for clarity).
  """
  @spec encrypt(t(), binary()) :: {binary(), t()}
  def encrypt(state, data), do: crypt(state, data)

  @doc """
  Decrypt data (alias for crypt/2 for clarity).
  """
  @spec decrypt(t(), binary()) :: {binary(), t()}
  def decrypt(state, data), do: crypt(state, data)
end
