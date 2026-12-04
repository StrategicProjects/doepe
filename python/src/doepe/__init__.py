"""Cliente fino, não oficial, da consulta pública do Diário Oficial de Pernambuco."""

from .cliente import (
    Bloqueado,
    Cliente,
    ErroDoepe,
    ErroHTTP,
    FormatoInesperado,
    LimiteExcedido,
    Materia,
    filtrar,
)

__version__ = "0.1.0"

__all__ = [
    "Bloqueado",
    "Cliente",
    "ErroDoepe",
    "ErroHTTP",
    "FormatoInesperado",
    "LimiteExcedido",
    "Materia",
    "filtrar",
]
