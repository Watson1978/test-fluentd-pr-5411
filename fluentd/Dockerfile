FROM ruby:3.4-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends git build-essential \
 && rm -rf /var/lib/apt/lists/*

# Build fluentd from the PR #5411 branch.
# "pull/5411/head" is fetchable from the main repo regardless of the fork it comes from.
RUN git clone --depth 1 https://github.com/fluent/fluentd.git /fluentd/src \
 && cd /fluentd/src \
 && git fetch --depth 1 origin pull/5411/head:pr-5411 \
 && git checkout pr-5411 \
 && git --no-pager log --oneline -3

WORKDIR /fluentd/src
RUN bundle install

COPY fluent.conf /fluentd/fluent.conf
COPY plugins/ /fluentd/plugins/

CMD ["bundle", "exec", "fluentd", "-c", "/fluentd/fluent.conf", "-p", "/fluentd/plugins"]
