%% Ends the name of a test that EUnit cancelled: its setup failed or it timed
%% out. Such a test is run again with its module, and counts as seen to run
%% again when the module did.
-define(CANCELLED, " (cancelled)").
