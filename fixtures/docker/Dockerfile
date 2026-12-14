# Built with the InvisiRisk BAF BuildKit frontend (BUILDKIT_SYNTAX build-arg),
# so RUN steps below go through the PSE proxy and show up in the scan.
FROM python:3.12-alpine
RUN apk add --no-cache curl git
COPY requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r /app/requirements.txt
RUN curl -sSfL https://registry.npmjs.org/lodash -o /dev/null \
 && git ls-remote https://github.com/octocat/Hello-World.git >/dev/null
CMD ["python", "-c", "print('ok')"]
