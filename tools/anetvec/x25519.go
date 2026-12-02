package main

import "crypto/ecdh"

// pubOf is the X25519 public key of a 32-byte private scalar.
func pubOf(sk []byte) []byte {
	k, err := ecdh.X25519().NewPrivateKey(sk)
	if err != nil {
		panic(err)
	}
	return k.PublicKey().Bytes()
}
