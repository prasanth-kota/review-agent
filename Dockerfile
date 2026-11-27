# Isolated Claude Code review agent.
# The image carries no credentials and none of the host's Claude state: the OAuth token is passed at run time,
# git reaches remotes through the forwarded host SSH agent, and only the repo under review is mounted.
FROM node:22.23.3-trixie-slim

ARG CLAUDE_CODE_VERSION=2.1.318
ARG GH_VERSION=2.103.0
ARG TARGETARCH

RUN apt-get update \
 && apt-get upgrade -y \
 && apt-get install -y --no-install-recommends git openssh-client ca-certificates curl jq ripgrep \
 && curl -fsSL "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${TARGETARCH}.tar.gz" \
    | tar -xz -C /tmp \
 && mv "/tmp/gh_${GH_VERSION}_linux_${TARGETARCH}/bin/gh" /usr/local/bin/gh \
 && rm -rf /tmp/gh_* /var/lib/apt/lists/* \
 && apt-get purge -y curl && apt-get autoremove -y \
 && npm install -g --include=optional "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" \
 && node "$(npm root -g)/@anthropic-ai/claude-code/install.cjs" \
 && npm cache clean --force

# Dedicated non-root user with its own, empty home: no host ~/.claude, sessions or memory ever exist here.
RUN useradd --create-home --uid 10001 --shell /bin/bash reviewer
COPY --chown=reviewer:reviewer reviewer/CLAUDE.md /home/reviewer/.claude/CLAUDE.md
COPY --chown=reviewer:reviewer reviewer/settings.json /home/reviewer/.claude/settings.json

USER reviewer
ENV HOME=/home/reviewer \
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
    DISABLE_AUTOUPDATER=1
WORKDIR /repo

ENTRYPOINT ["claude"]
