import json
import logging
import os
import time

import redis

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("eventhub-worker")

QUEUE = "email_jobs"


def main():
    client = redis.Redis(
        host=os.getenv("REDIS_HOST", "localhost"),
        port=int(os.getenv("REDIS_PORT", "6379")),
        decode_responses=True,
    )
    log.info("worker started, waiting for jobs on '%s'", QUEUE)
    while True:
        try:
            item = client.blpop(QUEUE, timeout=5)
        except redis.ConnectionError as exc:
            log.error("cannot reach redis: %s, retrying in 3s", exc)
            time.sleep(3)
            continue
        if item is None:
            continue
        job = json.loads(item[1])
        time.sleep(1)
        log.info(
            "sent confirmation email to %s <%s> for '%s'",
            job["name"],
            job["email"],
            job["event"],
        )


if __name__ == "__main__":
    main()
