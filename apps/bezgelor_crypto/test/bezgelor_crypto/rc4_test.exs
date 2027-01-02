defmodule BezgelorCrypto.RC4Test do
  use ExUnit.Case, async: true

  alias BezgelorCrypto.RC4

  # Widely published RC4 test vectors: {key, plaintext, ciphertext}.
  @vectors [
    {"Key", "Plaintext", "BBF316E8D940AF0AD3"},
    {"Wiki", "pedia", "1021BF0420"},
    {"Secret", "Attack at dawn", "45A01F645FC35B383552544B9BF5"}
  ]

  for init <- [:init, :init_fallback] do
    test "#{init} matches the published vectors" do
      for {key, plain, cipher} <- @vectors do
        {out, _} = RC4.encrypt(apply(RC4, unquote(init), [key]), plain)
        assert Base.encode16(out) == cipher
      end
    end

    # RFC 6229, 40-bit key: long enough that a wrong swap in the table shows.
    test "#{init} matches the RFC 6229 key stream at offsets 0 and 4096" do
      state = apply(RC4, unquote(init), [Base.decode16!("0102030405")])
      {stream, _} = RC4.encrypt(state, :binary.copy(<<0>>, 4112))

      assert Base.encode16(binary_part(stream, 0, 16)) == "B2396305F03DC027CCC3524A0A1118A8"
      assert Base.encode16(binary_part(stream, 4096, 16)) == "FF25B58995996707E51FBDF08B34D875"
    end

    test "#{init} carries the key stream over from one call to the next" do
      key = :crypto.strong_rand_bytes(32)
      data = :crypto.strong_rand_bytes(1000)
      <<a::binary-size(333), b::binary>> = data

      {whole, _} = RC4.encrypt(apply(RC4, unquote(init), [key]), data)
      {first, state} = RC4.encrypt(apply(RC4, unquote(init), [key]), a)
      {second, _} = RC4.encrypt(state, b)
      assert first <> second == whole

      {plain, _} = RC4.decrypt(apply(RC4, unquote(init), [key]), whole)
      assert plain == data
    end
  end
end
