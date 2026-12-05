"""Unofficial client for the public search of the Official Gazette of Pernambuco.

Names are in English; every public name also has a Portuguese alias.
"""

from .client import (
    Blocked,
    Bloqueado,
    Client,
    Cliente,
    DoepeError,
    ErroDoepe,
    ErroHTTP,
    FormatoInesperado,
    HTTPError,
    Item,
    LimiteExcedido,
    Materia,
    RateLimited,
    ResultadoBusca,
    SearchResult,
    UnexpectedFormat,
    filter_items,
    filtrar,
)

__version__ = "0.2.0.dev0"

__all__ = [
    "Blocked",
    "Client",
    "DoepeError",
    "HTTPError",
    "Item",
    "RateLimited",
    "SearchResult",
    "UnexpectedFormat",
    "filter_items",
    # Portuguese aliases
    "Bloqueado",
    "Cliente",
    "ErroDoepe",
    "ErroHTTP",
    "FormatoInesperado",
    "LimiteExcedido",
    "Materia",
    "ResultadoBusca",
    "filtrar",
]
