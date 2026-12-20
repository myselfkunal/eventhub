import redis

from . import config

client = redis.Redis(
    host=config.REDIS_HOST,
    port=config.REDIS_PORT,
    decode_responses=True,
    socket_connect_timeout=3,
)

EMAIL_QUEUE = "email_jobs"


def seats_key(event_id: int) -> str:
    return f"event:{event_id}:registered"
