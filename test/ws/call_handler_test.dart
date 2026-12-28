import 'package:flutter_test/flutter_test.dart';
import 'package:webitel_desk_track/ws/handlers/call_handler.dart';

const _callId = '11111111-2222-4333-8444-555555555555';
const _otherCallId = '66666666-7777-4888-8999-000000000000';

// An inbound call from a queue: the attempt comes with the call itself.
Map<String, dynamic> _queueCall(
  String event, {
  String id = _callId,
  Object attemptId = 77,
  bool reporting = false,
}) => {
  'event': 'call',
  'data': {
    'call': {
      'id': id,
      'event': event,
      'data': {
        'direction': 'inbound',
        'record_screen': true,
        'queue': {'attempt_id': attemptId, 'reporting': reporting},
      },
    },
  },
};

// The server omits the attempt when the wrap-up of a channel times out.
Map<String, dynamic> _freeChannel(String agentChannel) => {
  'event': 'channel',
  'data': {'channel': agentChannel, 'status': 'waiting'},
};

// A manual outbound call event: no task, no queue data.
Map<String, dynamic> _call(
  String event, {
  String id = _callId,
  bool recordScreen = true,
}) => {
  'event': 'call',
  'data': {
    'call': {
      'id': id,
      'event': event,
      'data': {'direction': 'outbound', 'record_screen': recordScreen},
    },
  },
};

Map<String, dynamic> _channel(
  String status, {
  Object attemptId = 734639,
  String agentChannel = 'out_call',
  Map<String, dynamic>? extra,
}) => {
  'event': 'channel',
  'data': {
    'attempt_id': attemptId,
    'channel': agentChannel,
    'status': status,
    ...?extra,
  },
};

Map<String, dynamic> _distribute({
  String agentChannelId = _callId,
  Object? hasReporting = true,
  Object attemptId = 734639,
  String agentChannel = 'out_call',
}) => _channel(
  'distribute',
  attemptId: attemptId,
  agentChannel: agentChannel,
  extra: {
    'distribute': {
      'agent_channel_id': agentChannelId,
      'channel': agentChannel,
      'has_reporting': hasReporting,
    },
  },
);

void main() {
  late CallHandler handler;
  late List<(bool, String?)> updates;

  void onUpdate(bool active, String? callId) => updates.add((active, callId));
  void call(Map<String, dynamic> e) => handler.handleCallEvent(e, onUpdate);
  void channel(Map<String, dynamic> e) =>
      handler.handleChannelEvent(e, onUpdate);

  setUp(() {
    handler = CallHandler();
    updates = [];
  });

  test('outbound recording lasts until post-processing ends even when '
      'hangup comes before processing', () {
    call(_call('ringing', recordScreen: false));
    call(_call('update'));
    channel(_distribute());
    channel(_channel('offering'));
    channel(_channel('bridged'));
    call(_call('active', recordScreen: false));
    call(_call('hangup', recordScreen: false));

    expect(handler.screenRecordingActive, isTrue, reason: 'survives hangup');
    expect(updates, [(true, _callId)]);

    channel(
      _channel(
        'processing',
        extra: {
          'processing': {'sec': 10},
        },
      ),
    );
    expect(updates, [(true, _callId)], reason: 'no restart, no stop');

    channel(_channel('waiting'));
    expect(handler.screenRecordingActive, isFalse);
    expect(updates, [(true, _callId), (false, null)]);
    expect(handler.postProcessing, isEmpty);
    expect(handler.activeCalls, isEmpty);
  });

  test('distribute before the recorded call event still binds', () {
    channel(_distribute());
    expect(updates, isEmpty, reason: 'nothing recorded yet');
    expect(handler.postProcessing, isEmpty);

    call(_call('update'));
    expect(handler.postProcessing.single['attempt_id'], '734639');
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isTrue);

    channel(_channel('waiting'));
    expect(updates, [(true, _callId), (false, null)]);
  });

  test('processing before hangup keeps working', () {
    call(_call('update'));
    channel(_distribute());
    channel(_channel('processing'));
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isTrue);
    channel(_channel('waiting'));
    expect(updates, [(true, _callId), (false, null)]);
  });

  test('without reporting the recording stops at hangup', () {
    call(_call('update'));
    channel(_distribute(hasReporting: false));
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isFalse);
    expect(updates, [(true, _callId), (false, null)]);
  });

  test('has_reporting as the string "true" counts, like in call events', () {
    call(_call('update'));
    channel(_distribute(hasReporting: 'true'));
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isTrue);
  });

  test('has_reporting "false" or missing does not keep the recording', () {
    for (final value in ['false', null]) {
      handler.clear();
      call(_call('update'));
      channel(_distribute(hasReporting: value));
      call(_call('hangup', recordScreen: false));
      expect(handler.screenRecordingActive, isFalse, reason: '$value');
    }
  });

  test('a distribute without agent_channel_id is ignored', () {
    call(_call('update'));
    channel(
      _channel(
        'distribute',
        extra: {
          'distribute': {'has_reporting': true},
        },
      ),
    );
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isFalse);
  });

  test('a call that is not recorded never starts recording via '
      'distribute', () {
    call(_call('update', recordScreen: false));
    channel(_distribute());
    expect(handler.postProcessing, isEmpty);
    expect(handler.screenRecordingActive, isFalse);
    expect(updates, isEmpty);
  });

  test('distribute for another channel does not keep this recording', () {
    call(_call('update'));
    channel(_distribute(agentChannelId: _otherCallId));
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isFalse);
    expect(updates, [(true, _callId), (false, null)]);
  });

  test('a duplicate distribute registers post-processing once', () {
    call(_call('update'));
    channel(_distribute());
    channel(_distribute());
    call(_call('update'));
    expect(handler.postProcessing, hasLength(1));
  });

  test('an unanswered call ends on missed without processing', () {
    call(_call('update'));
    channel(_distribute());
    call(_call('hangup', recordScreen: false));
    channel(_channel('missed'));
    expect(handler.screenRecordingActive, isFalse);
    expect(updates, [(true, _callId), (false, null)]);
  });

  test('the end of an attempt cleans up its pending binding', () {
    channel(_distribute());
    channel(_channel('waiting'));
    call(_call('update'));
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isFalse);
  });

  test('hangup of an unrecorded call cleans up its pending binding', () {
    channel(_distribute());
    call(_call('hangup', recordScreen: false));
    call(_call('update'));
    expect(handler.postProcessing, isEmpty);
  });

  test('inbound queue call: task and distribute register post-processing '
      'once', () {
    const member = '99999999-8888-4777-8666-555555555555';
    Map<String, dynamic> inbound(String event) => {
      'event': 'call',
      'data': {
        'call': {
          'id': _callId,
          'parent_id': member,
          'event': event,
          'task': {'attempt_id': 77, 'has_reporting': true},
          'data': {'record_screen': true},
        },
      },
    };

    channel(_distribute(attemptId: 77, agentChannel: 'call'));
    call(inbound('ringing'));
    call(inbound('active'));
    expect(handler.postProcessing, hasLength(1));

    call(inbound('hangup'));
    expect(handler.screenRecordingActive, isTrue);
    channel(_channel('processing', attemptId: 77, agentChannel: 'call'));
    channel(_channel('waiting', attemptId: 77, agentChannel: 'call'));
    expect(updates, [(true, member), (false, null)]);
  });

  test('waiting for the bound attempt ends a call whose hangup was lost', () {
    call(_call('update'));
    channel(_distribute());
    channel(_channel('waiting'));
    expect(handler.activeCalls, isEmpty);
    expect(updates, [(true, _callId), (false, null)]);
  });

  group('waiting without an attempt', () {
    void queueCall({
      String id = _callId,
      Object attemptId = 77,
      bool reporting = false,
    }) {
      call(
        _queueCall(
          'ringing',
          id: id,
          attemptId: attemptId,
          reporting: reporting,
        ),
      );
      channel(
        _distribute(
          agentChannelId: id,
          attemptId: attemptId,
          agentChannel: 'call',
          hasReporting: reporting,
        ),
      );
      channel(_channel('bridged', attemptId: attemptId, agentChannel: 'call'));
    }

    test('ends a queue call whose hangup was lost, and the next call '
        'starts a new recording', () {
      queueCall();
      channel(_freeChannel('call'));
      expect(handler.activeCalls, isEmpty);
      expect(updates, [(true, _callId), (false, null)]);

      queueCall(id: _otherCallId, attemptId: 78);
      expect(updates.last, (true, _otherCallId));
      expect(updates, hasLength(3));
    });

    test('ends a lost call that follows a completed one', () {
      queueCall();
      call(_queueCall('hangup'));
      channel(_channel('wrap_time', attemptId: 77, agentChannel: 'call'));
      channel(_freeChannel('call'));

      queueCall(id: _otherCallId, attemptId: 78);
      channel(_freeChannel('call'));
      expect(handler.activeCalls, isEmpty);
      expect(updates.last, (false, null));
    });

    test('keeps a call placed during the wrap-up of the previous one', () {
      for (final wrapUp in ['wrap_time', 'missed']) {
        handler.clear();
        updates.clear();
        queueCall();
        channel(_channel(wrapUp, attemptId: 77, agentChannel: 'call'));
        queueCall(id: _otherCallId, attemptId: 78);
        updates.clear();

        channel(_freeChannel('call'));
        expect(handler.activeCalls.single['callId'], _otherCallId);
        expect(updates, isEmpty, reason: wrapUp);

        channel(_freeChannel('call'));
        expect(updates, [(false, null)], reason: 'that wrap-up is over');
      }
    });

    test('keeps such a call when a chat ends in the meantime', () {
      queueCall();
      channel(_channel('wrap_time', attemptId: 77, agentChannel: 'call'));
      queueCall(id: _otherCallId, attemptId: 78);
      channel(_channel('waiting', attemptId: 90, agentChannel: 'chat'));
      channel(_freeChannel('call'));
      expect(handler.activeCalls.single['callId'], _otherCallId);
    });

    test('keeps a call distributed again with the attempt that was missed', () {
      queueCall();
      channel(_channel('missed', attemptId: 77, agentChannel: 'call'));
      queueCall(id: _otherCallId);
      channel(_freeChannel('call'));
      expect(handler.activeCalls.single['callId'], _otherCallId);
    });

    test('ends a lost call after the next call completes', () {
      queueCall();
      queueCall(id: _otherCallId, attemptId: 78);
      call(_queueCall('hangup', id: _otherCallId, attemptId: 78));
      channel(_channel('wrap_time', attemptId: 78, agentChannel: 'call'));
      expect(handler.screenRecordingActive, isTrue);

      channel(_freeChannel('call'));
      expect(updates, [(true, _callId), (false, null)]);
    });

    test('ends a lost call after a cancelled attempt', () {
      queueCall();
      channel(_channel('wrap_time', attemptId: 77, agentChannel: 'call'));
      channel(_channel('offering', attemptId: 78, agentChannel: 'call'));
      channel(_channel('waiting', attemptId: 78, agentChannel: 'call'));

      queueCall(id: _otherCallId, attemptId: 79);
      channel(_freeChannel('call'));
      expect(handler.activeCalls, isEmpty);
    });

    test('keeps an outbound call when a second one has ended', () {
      call(_call('update'));
      channel(_distribute());
      call(_call('update', id: _otherCallId));
      channel(_distribute(agentChannelId: _otherCallId, attemptId: 734640));
      call(_call('hangup', id: _otherCallId));
      channel(_channel('wrap_time', attemptId: 734640));

      channel(_freeChannel('out_call'));
      expect(handler.activeCalls.single['callId'], _callId);
      expect(updates, [(true, _callId)]);
    });

    test('ends post-processing that was never confirmed', () {
      queueCall(reporting: true);
      call(_queueCall('hangup'));
      expect(handler.screenRecordingActive, isTrue);

      channel(_freeChannel('call'));
      expect(handler.postProcessing, isEmpty);
      expect(updates, [(true, _callId), (false, null)]);
    });

    test('ends the call when distribute was not received', () {
      call(_queueCall('ringing'));
      channel(_channel('bridged', attemptId: 77, agentChannel: 'call'));
      channel(_freeChannel('call'));
      expect(updates, [(true, _callId), (false, null)]);
    });

    test('keeps an outbound call with an attempt', () {
      call(_call('update'));
      channel(_distribute());
      channel(_freeChannel('call'));
      channel(_freeChannel('out_call'));
      channel(_freeChannel('chat'));
      expect(handler.activeCalls, hasLength(1));
      expect(updates, [(true, _callId)]);
    });

    test('keeps a manual call that has no attempt', () {
      call(_call('update'));
      channel(_freeChannel('call'));
      channel(_freeChannel('out_call'));
      expect(updates, [(true, _callId)]);
    });

    test('ends only the lost call when a manual call is in progress', () {
      queueCall();
      call(_call('update', id: _otherCallId));
      channel(_freeChannel('call'));
      expect(handler.activeCalls.single['callId'], _otherCallId);
      expect(updates, [(true, _callId)]);
    });

    test('drops the pending binding of its channel', () {
      channel(_distribute(agentChannel: 'call'));
      channel(_freeChannel('call'));
      call(_call('update'));
      expect(handler.postProcessing, isEmpty);
    });

    test('changes nothing for another status', () {
      queueCall();
      channel({
        'event': 'channel',
        'data': {'channel': 'call', 'status': 'bridged'},
      });
      expect(updates, [(true, _callId)]);
    });

    test('changes nothing when no channel is given', () {
      queueCall();
      channel({
        'event': 'channel',
        'data': {'status': 'waiting'},
      });
      expect(updates, [(true, _callId)]);
    });

    test('keeps a call known only from call events since clear', () {
      queueCall();
      handler.clear();
      call(_queueCall('update'));
      channel(_freeChannel('call'));
      expect(handler.activeCalls, hasLength(1));
    });

    test('clear forgets the wrap-up of a previous session', () {
      queueCall();
      channel(_channel('wrap_time', attemptId: 77, agentChannel: 'call'));
      handler.clear();
      queueCall(attemptId: 78);
      channel(_freeChannel('call'));
      expect(handler.activeCalls, isEmpty);
    });
  });

  test('a malformed distribute payload is ignored without throwing', () {
    call(_call('update'));
    channel(_channel('distribute', extra: {'distribute': 'oops'}));
    channel({'event': 'channel', 'data': 'oops'});
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isFalse);
  });

  test('a distribute without any attempt id is ignored without throwing', () {
    call(_call('update'));
    channel({
      'event': 'channel',
      'data': {'status': 'distribute', 'distribute': 'oops'},
    });
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isFalse);
  });

  test('post-processing of an unrecorded call does not switch recording '
      'on', () {
    call(_call('update', recordScreen: false));
    call(_call('hangup', recordScreen: false));
    channel(_channel('processing'));
    expect(handler.screenRecordingActive, isFalse);
    expect(handler.postProcessing, isEmpty);
    channel(_channel('waiting'));
    expect(updates, isEmpty, reason: 'no stop that could kill a manual one');
  });

  test('a recorded call during unrecorded post-processing starts '
      'recording', () {
    channel(_channel('processing', attemptId: 1));
    call(_call('update', id: _otherCallId));
    expect(updates, [(true, _otherCallId)]);
  });

  test('processing during a recorded call without distribute still keeps '
      'the recording until it ends', () {
    call(_call('update'));
    channel(_channel('processing'));
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isTrue);
    channel(_channel('waiting'));
    expect(updates, [(true, _callId), (false, null)]);
  });

  test('clear drops pending bindings', () {
    channel(_distribute());
    handler.clear();
    call(_call('update'));
    call(_call('hangup', recordScreen: false));
    expect(handler.screenRecordingActive, isFalse);
  });
}
