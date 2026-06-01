unit MainForm;

{
  Git Helper - a small VCL front-end for everyday Git commands.

  It runs the real `git` executable as a child process, captures both
  stdout and stderr through an anonymous pipe, and shows the result in a
  memo. Supported actions: Status, Add all, Commit, Push.

  The whole UI is built in code (FormCreate -> BuildUI) so the project
  compiles and runs without design-time component placement.

  Design note: RunGit waits for the process to finish before returning
  (synchronous). This keeps the code simple and predictable; the UI is
  briefly unresponsive during long operations such as Push, which is an
  acceptable trade-off for a small helper tool.
}

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes,
  Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ExtCtrls,
  Vcl.ComCtrls, Vcl.Graphics, System.IOUtils, System.UITypes;

type
  TfrmMain = class(TForm)
    procedure FormCreate(Sender: TObject);
  private
    FEdRepo: TEdit;
    FEdCommit: TEdit;
    FMemo: TMemo;
    FStatusBar: TStatusBar;
    FButtons: array of TButton;
    function RunGit(const AArgs: string; out AOutput: string): Cardinal;
    procedure RunAndShow(const ATitle, AArgs: string);
    function RepoPathValid: Boolean;
    procedure Log(const AText: string);
    procedure BuildUI;
    procedure DoBrowse(Sender: TObject);
    procedure DoStatus(Sender: TObject);
    procedure DoAdd(Sender: TObject);
    procedure DoCommit(Sender: TObject);
    procedure DoPush(Sender: TObject);
    procedure DoClear(Sender: TObject);
    procedure SetButtonsEnabled(AEnabled: Boolean);
  end;

var
  frmMain: TfrmMain;

implementation

{$R *.dfm}

uses
  Vcl.FileCtrl;

const
  // Restrained palette: one dark base for the toolbar and log, plus a
  // near-white text colour. Keeps the tool looking clean, not loud.
  clBase = TColor($00322A24);   // dark slate
  clText = TColor($00E8E8E8);   // near-white

{ ------------------------------------------------------------------
  RunGit: start `git AArgs` inside the selected repository folder,
  capture combined stdout+stderr, and return the process exit code.

  Git writes a lot of normal information to stderr (progress, branch
  hints), so both streams are merged into one pipe and shown together.
  ------------------------------------------------------------------ }
function TfrmMain.RunGit(const AArgs: string; out AOutput: string): Cardinal;
var
  SA: TSecurityAttributes;
  SI: TStartupInfo;
  PI: TProcessInformation;
  ReadPipe, WritePipe: THandle;
  CmdLine: string;
  WorkDir: string;
  Buffer: array[0..4095] of Byte;
  BytesRead: DWORD;
  Chunk: AnsiString;
  Raw: AnsiString;
  ExitCode: DWORD;
begin
  Result := High(Cardinal);
  AOutput := '';
  Raw := '';

  // Pipe that the child process inherits as its stdout/stderr.
  FillChar(SA, SizeOf(SA), 0);
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  SA.lpSecurityDescriptor := nil;

  if not CreatePipe(ReadPipe, WritePipe, @SA, 0) then
  begin
    AOutput := 'Failed to create pipe.';
    Exit;
  end;

  try
    // Make sure our read end is NOT inherited by the child.
    SetHandleInformation(ReadPipe, HANDLE_FLAG_INHERIT, 0);

    FillChar(SI, SizeOf(SI), 0);
    SI.cb := SizeOf(SI);
    SI.dwFlags := STARTF_USESHOWWINDOW or STARTF_USESTDHANDLES;
    SI.wShowWindow := SW_HIDE;          // no flashing console window
    SI.hStdOutput := WritePipe;
    SI.hStdError  := WritePipe;          // merge stderr into the same pipe
    SI.hStdInput  := GetStdHandle(STD_INPUT_HANDLE);

    CmdLine := 'git ' + AArgs;
    WorkDir := Trim(FEdRepo.Text);

    FillChar(PI, SizeOf(PI), 0);

    // CreateProcessW needs a writable buffer for the command line.
    if not CreateProcess(nil, PChar(CmdLine), nil, nil, True,
         CREATE_NO_WINDOW, nil, PChar(WorkDir), SI, PI) then
    begin
      AOutput := Format('Failed to start git (error %d). ' +
        'Is Git installed and on PATH?', [GetLastError]);
      Exit;
    end;

    // The parent must close its copy of the write end, otherwise the
    // ReadFile loop below never sees end-of-file.
    CloseHandle(WritePipe);
    WritePipe := 0;

    // Drain the pipe until the child closes it.
    repeat
      BytesRead := 0;
      if not ReadFile(ReadPipe, Buffer, SizeOf(Buffer), BytesRead, nil) then
        Break;
      if BytesRead = 0 then
        Break;
      SetLength(Chunk, BytesRead);
      Move(Buffer[0], Chunk[1], BytesRead);
      Raw := Raw + Chunk;
    until False;

    WaitForSingleObject(PI.hProcess, INFINITE);
    if GetExitCodeProcess(PI.hProcess, ExitCode) then
      Result := ExitCode;

    CloseHandle(PI.hThread);
    CloseHandle(PI.hProcess);

    // Git output is UTF-8; decode it for display.
    AOutput := UTF8ToString(Raw);
    // Git separates lines with a bare LF (#10). A Windows TMemo needs a
    // full CRLF (#13#10) to break lines, so normalise before display:
    // first collapse any existing CRLF to LF, then expand every LF to CRLF.
    AOutput := StringReplace(AOutput, #13#10, #10, [rfReplaceAll]);
    AOutput := StringReplace(AOutput, #10, #13#10, [rfReplaceAll]);
  finally
    if ReadPipe <> 0 then
      CloseHandle(ReadPipe);
    if WritePipe <> 0 then
      CloseHandle(WritePipe);
  end;
end;

{ ------------------------------------------------------------------ }

procedure TfrmMain.Log(const AText: string);
begin
  FMemo.Lines.Add(AText);
end;

function TfrmMain.RepoPathValid: Boolean;
var
  Path: string;
begin
  Path := Trim(FEdRepo.Text);
  Result := (Path <> '') and TDirectory.Exists(Path) and
            TDirectory.Exists(IncludeTrailingPathDelimiter(Path) + '.git');
  if not Result then
    MessageDlg(
      'Please select a valid Git repository folder ' +
      '(a folder that contains a .git subfolder).',
      mtWarning, [mbOK], 0);
end;

procedure TfrmMain.SetButtonsEnabled(AEnabled: Boolean);
var
  B: TButton;
begin
  for B in FButtons do
    B.Enabled := AEnabled;
end;

{ Run a git command and print a titled block into the memo. }
procedure TfrmMain.RunAndShow(const ATitle, AArgs: string);
var
  Output: string;
  Code: Cardinal;
begin
  if not RepoPathValid then
    Exit;

  SetButtonsEnabled(False);
  Screen.Cursor := crHourGlass;
  try
    Log('▶  git ' + AArgs);

    Code := RunGit(AArgs, Output);

    if Trim(Output) <> '' then
      Log(TrimRight(Output));

    if Code = 0 then
      Log('✓  ' + ATitle + ' completed.')
    else
      Log(Format('✗  %s failed (exit code %d).', [ATitle, Code]));
    Log('');

    FStatusBar.SimpleText := Format('  Last action: %s   (exit code %d)',
      [ATitle, Code]);
  finally
    Screen.Cursor := crDefault;
    SetButtonsEnabled(True);
    // Scroll to the newest line.
    SendMessage(FMemo.Handle, EM_LINESCROLL, 0, FMemo.Lines.Count);
  end;
end;

{ ---------------- action handlers ---------------- }

procedure TfrmMain.DoBrowse(Sender: TObject);
var
  Dir: string;
begin
  Dir := Trim(FEdRepo.Text);
  if SelectDirectory('Select a Git repository folder', '', Dir) then
    FEdRepo.Text := Dir;
end;

procedure TfrmMain.DoStatus(Sender: TObject);
begin
  RunAndShow('Status', 'status');
end;

procedure TfrmMain.DoAdd(Sender: TObject);
begin
  RunAndShow('Add all', 'add .');
end;

procedure TfrmMain.DoCommit(Sender: TObject);
var
  Msg: string;
begin
  Msg := Trim(FEdCommit.Text);
  if Msg = '' then
  begin
    MessageDlg('Please type a commit message first.', mtWarning, [mbOK], 0);
    FEdCommit.SetFocus;
    Exit;
  end;
  // Wrap the message in quotes and escape embedded double quotes.
  Msg := StringReplace(Msg, '"', '""', [rfReplaceAll]);
  RunAndShow('Commit', Format('commit -m "%s"', [Msg]));
end;

procedure TfrmMain.DoPush(Sender: TObject);
begin
  RunAndShow('Push', 'push');
end;

procedure TfrmMain.DoClear(Sender: TObject);
begin
  FMemo.Clear;
  FStatusBar.SimpleText := '  Cleared.';
end;

{ ---------------- UI ---------------- }

procedure TfrmMain.BuildUI;
var
  pnlTop, pnlActions: TPanel;
  lblRepo, lblCommit: TLabel;
  btnBrowse: TButton;

  function MakeButton(AParent: TWinControl; const ACaption: string;
    ALeft, ATop, AWidth: Integer; AHandler: TNotifyEvent;
    ATrack: Boolean = True): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := AParent;
    Result.Caption := ACaption;
    Result.Left := ALeft;
    Result.Top := ATop;
    Result.Width := AWidth;
    Result.Height := 32;
    Result.OnClick := AHandler;
    Result.Cursor := crHandPoint;
    if ATrack then
    begin
      SetLength(FButtons, Length(FButtons) + 1);
      FButtons[High(FButtons)] := Result;
    end;
  end;

begin
  Color := clWhite;

  // --- top: repository selector ---
  pnlTop := TPanel.Create(Self);
  pnlTop.Parent := Self;
  pnlTop.Align := alTop;
  pnlTop.Height := 94;
  pnlTop.BevelOuter := bvNone;
  pnlTop.ParentBackground := False;
  pnlTop.Color := clWhite;

  lblRepo := TLabel.Create(Self);
  lblRepo.Parent := pnlTop;
  lblRepo.Caption := 'Repository folder';
  lblRepo.Left := 14;
  lblRepo.Top := 12;
  lblRepo.Font.Style := [fsBold];

  FEdRepo := TEdit.Create(Self);
  FEdRepo.Parent := pnlTop;
  FEdRepo.Left := 14;
  FEdRepo.Top := 32;
  FEdRepo.Width := 676;
  FEdRepo.Text := GetCurrentDir;

  btnBrowse := MakeButton(pnlTop, 'Browse…', 698, 31, 100, DoBrowse, False);

  lblCommit := TLabel.Create(Self);
  lblCommit.Parent := pnlTop;
  lblCommit.Caption := 'Commit message';
  lblCommit.Left := 14;
  lblCommit.Top := 66;
  lblCommit.Font.Style := [fsBold];

  FEdCommit := TEdit.Create(Self);
  FEdCommit.Parent := pnlTop;
  FEdCommit.Left := 128;
  FEdCommit.Top := 63;
  FEdCommit.Width := 670;
  FEdCommit.TextHint := 'Describe what you changed…';

  // --- actions row (dark bar) ---
  pnlActions := TPanel.Create(Self);
  pnlActions.Parent := Self;
  pnlActions.Align := alTop;
  pnlActions.Height := 50;
  pnlActions.BevelOuter := bvNone;
  pnlActions.ParentBackground := False;
  pnlActions.Color := clBase;

  MakeButton(pnlActions, 'Status',  14,  9, 120, DoStatus);
  MakeButton(pnlActions, 'Add all', 142, 9, 120, DoAdd);
  MakeButton(pnlActions, 'Commit',  270, 9, 120, DoCommit);
  MakeButton(pnlActions, 'Push',    398, 9, 120, DoPush);
  MakeButton(pnlActions, 'Clear',   526, 9, 120, DoClear, False);

  // --- status bar (bottom) ---
  FStatusBar := TStatusBar.Create(Self);
  FStatusBar.Parent := Self;
  FStatusBar.SimplePanel := True;
  FStatusBar.SimpleText := '  Ready.';

  // --- output log (fills the rest, terminal-style) ---
  FMemo := TMemo.Create(Self);
  FMemo.Parent := Self;
  FMemo.Align := alClient;
  FMemo.ScrollBars := ssVertical;
  FMemo.ReadOnly := True;
  FMemo.WordWrap := True;
  FMemo.BorderStyle := bsNone;
  FMemo.Font.Name := 'Consolas';
  FMemo.Font.Size := 10;
  FMemo.Font.Color := clText;
  FMemo.Color := clBase;
  // Give the text a small inner margin so it does not hug the left edge.
  // EM_SETMARGINS with EC_LEFTMARGIN|EC_RIGHTMARGIN sets pixel margins.
  SendMessage(FMemo.Handle, EM_SETMARGINS,
    EC_LEFTMARGIN or EC_RIGHTMARGIN, MakeLong(10, 10));
  FMemo.Lines.Add('Git Helper ready.');
  FMemo.Lines.Add('Select a repository folder and choose an action.');
  FMemo.Lines.Add('');
end;

procedure TfrmMain.FormCreate(Sender: TObject);
begin
  BuildUI;
end;

end.
