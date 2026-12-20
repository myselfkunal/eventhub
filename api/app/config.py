import os


def env(name: str, default: str) -> str:
    return os.getenv(name, default)


DB_HOST = env("DB_HOST", "localhost")
DB_PORT = int(env("DB_PORT", "5432"))
DB_NAME = env("DB_NAME", "eventhub")
DB_USER = env("DB_USER", "eventhub")
DB_PASSWORD = env("DB_PASSWORD", "")

REDIS_HOST = env("REDIS_HOST", "localhost")
REDIS_PORT = int(env("REDIS_PORT", "6379"))

APP_ENV = env("APP_ENV", "development")
