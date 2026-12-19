' 📘 main.brs: ponto de entrada do canal Roku. Cria a tela (roSGScreen), abre a cena principal (MainScene)
'    e fica esperando até o usuário sair do canal.
sub Main()
    screen = CreateObject("roSGScreen")
    port = CreateObject("roMessagePort")
    screen.SetMessagePort(port)
    screen.CreateScene("MainScene")
    screen.Show()
    while true
        msg = wait(0, port)
        if type(msg) = "roSGScreenEvent" and msg.IsScreenClosed() then return
    end while
end sub
