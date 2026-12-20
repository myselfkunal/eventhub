from contextlib import contextmanager

import psycopg
from psycopg.rows import dict_row

from . import config


def conninfo() -> str:
    return (
        f"host={config.DB_HOST} port={config.DB_PORT} dbname={config.DB_NAME} "
        f"user={config.DB_USER} password={config.DB_PASSWORD} connect_timeout=3"
    )


@contextmanager
def get_conn():
    with psycopg.connect(conninfo(), row_factory=dict_row) as conn:
        yield conn
