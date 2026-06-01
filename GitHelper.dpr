program GitHelper;

uses
  Vcl.Forms,
  MainForm in 'MainForm.pas' {frmMain};

{$R *.res}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.Title := 'Git Helper';
  Application.CreateForm(TfrmMain, frmMain);
  Application.Run;
end.
